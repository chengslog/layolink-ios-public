import Foundation
#if canImport(Security)
import CryptoKit
import Security
#endif

@main struct LocalAuthFlow {
    static func reject(_ f:() throws -> Void) {
        do { try f(); fatalError("Invalid authorization accepted") } catch {}
    }
    #if canImport(Security)
    static func b64(_ data:Data) -> String {
        data.base64EncodedString().replacingOccurrences(of:"+",with:"-")
            .replacingOccurrences(of:"/",with:"_").replacingOccurrences(of:"=",with:"")
    }
    // The ephemeral test key and mock issuer are never used in the app or sent anywhere.
    static func identity(_ grant:LocalAuthorization.Exchange,_ attempt:LocalAuthorization) throws {
        let attrs = [kSecAttrKeyType as String:kSecAttrKeyTypeRSA,kSecAttrKeySizeInBits as String:2048] as [String:Any]
        let fixture=SecKeyCreateRandomKey(attrs as CFDictionary,nil)!
        let bytes=SecKeyCopyExternalRepresentation(SecKeyCopyPublicKey(fixture)!,nil)! as Data
        precondition(bytes.count == 270 && Array(bytes.suffix(5)) == [2,3,1,0,1])
        let jwk=["kid":"unit","kty":"RSA","alg":"RS256","n":b64(bytes.subdata(in:9..<265)),"e":"AQAB"]
        let issuer="https://issuer.example.org"
        func signed(_ exp:Double, aud: Any? = nil, azp: String? = nil) throws -> String {
            var payload: [String:Any]=["iss":issuer,"aud":aud ?? grant.client,"sub":"fixture","nonce":attempt.nonce,"exp":exp]
            if let azp { payload["azp"] = azp }
            let h=b64(Data(#"{"alg":"RS256","kid":"unit"}"#.utf8))
            let content=try h+"."+b64(JSONSerialization.data(withJSONObject:payload))
            let signature=SecKeyCreateSignature(fixture,.rsaSignatureMessagePKCS1v15SHA256,Data(content.utf8) as CFData,nil)!
            return content+"."+b64(signature as Data)
        }
        let jwt=try signed(Date().timeIntervalSince1970+300)
        let arrayAudJWT=try signed(Date().timeIntervalSince1970+300, aud:[grant.client])
        let multiAudJWT=try signed(Date().timeIntervalSince1970+300, aud:[grant.client, "other_audience"], azp:grant.client)
        let badAzpJWT=try signed(Date().timeIntervalSince1970+300, aud:[grant.client, "other_audience"], azp:"other_audience")
        func verify(_ text:String,nonce:String?=nil,client:String?=nil,iss:String?=nil) throws -> String {
            try PlanIdentity.verify(text,nonce:nonce ?? attempt.nonce,client:client ?? grant.client,issuer:iss ?? issuer,jwks:[jwk]).0
        }
        let subject=try verify(jwt)
        precondition(subject=="fixture")
        let single = try verify(arrayAudJWT)
        let multi = try verify(multiAudJWT)
        precondition(single == "fixture" && multi == "fixture")
        reject { _ = try verify(signed(Date().timeIntervalSince1970+300,aud:[grant.client,"other"])) }
        reject { _ = try verify(signed(Date().timeIntervalSince1970-1)) }
        reject { _ = try verify(badAzpJWT) }
        reject { _ = try verify(jwt,nonce:"other") }
        reject { _ = try verify(jwt,client:"other") }
        reject { _ = try verify(jwt,iss:"https://other.example.org") }
        reject { _ = try verify(signed(1)) }
        reject { _ = try verify(jwt+"AA") }
        print("PASS   Ephemeral mock issuer: signature, issuer, string/array audience, azp, nonce, expiry and subject")
    }
    #endif
    static func main() throws {
        let host="urn:uuid:"+UUID().uuidString.lowercased()
        let flow=LocalAuthorization(previous:nil,hostID:host)
        #if canImport(Security)
        let challenge=b64(Data(SHA256.hash(data:Data(flow.verifier.utf8))))
        #else
        let challenge=String(repeating:"A",count:43)
        #endif
        let port:UInt16=43721
        func request(_ flow:LocalAuthorization, _ port:UInt16) throws -> [String:String] {
            let url=try flow.authorize(port:port,challenge:challenge)
            return Dictionary(uniqueKeysWithValues:URLComponents(url:url,resolvingAgainstBaseURL:false)!.queryItems!.map { ($0.name,$0.value!) })
        }
        let q=try request(flow,port)
        precondition(q["client_id"]==LocalAuthorization.first && q["ext_agent_host_id"]==host)
        precondition(q["agent_name_hint"]==LocalAuthorization.name && q["code_challenge_method"]=="S256")
        precondition(q["nonce"]==flow.nonce && q["state"]==flow.state && q["code_challenge"]==challenge)
        func returned(_ flow:LocalAuthorization,_ tail:String,_ host:String="127.0.0.1") throws -> LocalAuthorization.Exchange {
            let h="GET /auth/callback?state="+flow.state+tail+" HTTP/1.1\r\nHost: "+host+":\(port)"
            return try flow.exchange(flow.callback(h,port:port),port:port)
        }
        let issued="unit_registered"
        let ok="&code=fixture&client_id="+issued
        let grant=try returned(flow,ok)
        precondition(grant.client==issued && grant.form["client_id"]==issued && grant.form["redirect_uri"]==q["redirect_uri"])
        precondition(grant.form["resource"]==q["resource"] && grant.form["code_verifier"]==flow.verifier)
        precondition(grant.form["client_secret"]==nil && q["code_verifier"]==nil)
        for bad in ["&code=fixture","&error=access_denied",ok+"&error=access_denied",ok+"&state=other",
                    ok+"&code=duplicate",ok+"&client_id=other","&code=fixture&client_id=dynamic_agent_client"] {
            reject { _ = try returned(flow,bad) }
        }
        reject { _ = try returned(flow,ok,"localhost") }
        reject { _ = try returned(LocalAuthorization(previous:nil,hostID:host,now:-301),ok) }
        let again=LocalAuthorization(previous:grant.client,hostID:host)
        let q2=try request(again,port+1)
        precondition(q2["agent_name_hint"]==nil && q2["client_id"]==issued && q2["ext_agent_host_id"]==host)
        precondition(q2["redirect_uri"] != q["redirect_uri"] && q2["nonce"] != q["nonce"] && q2["state"] != q["state"])
        let retry=try request(LocalAuthorization(previous:issued,hostID:host,consent:true),port)
        precondition(q["prompt"] == nil && q2["prompt"] == nil && retry["prompt"] == "consent")
        let resumed=try returned(again,"&code=fixture")
        precondition(resumed.client==issued)
        reject { _ = try returned(again,"&code=fixture&client_id=other") }
        #if canImport(Security)
        try identity(grant,flow)
        #endif
        precondition(!PlanProtocol.allowsInference("openid resource.invoke",refreshing:false))
        precondition(!PlanProtocol.allowsInference("openid chatgpt.tokens.use.direct",refreshing:false))
        precondition(PlanProtocol.allowsInference(PlanProtocol.scope,refreshing:false))
        let list=try StudioProvider.catalog(["models":[["visibility":"list","slug":"fixture"]]])
        let r=try StudioProvider.responses("synthetic",instructions:"test",model:"",list:list,access:"synthetic")
        let body=try JSONSerialization.jsonObject(with:r.httpBody!) as! [String:Any]
        precondition(body["store"] as? Bool==false && body["stream"] as? Bool==true && body["model"] as? String=="fixture")
        var stream=PlanProtocol.Stream()
        _ = try stream.consume(#"data: {"type":"response.output_text.delta","delta":"fixture"}"#)
        let output=try stream.consume(#"data: {"type":"response.completed"}"#)
        precondition(output=="fixture")
        print("PASS   Synthetic registration, cancellation, expiry, binding, grant checks, catalog and unsent Responses stream")
    }
}
