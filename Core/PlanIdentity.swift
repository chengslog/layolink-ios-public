#if canImport(Security)
import Foundation
import Security

private extension Data {
    init?(url64: String) {
        let s = url64.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        self.init(base64Encoded: s + String(repeating: "=", count: (4 - s.count % 4) % 4))
    }
}

enum PlanIdentity {
    static func verify(_ jwt:String, nonce:String, client:String, issuer:String, jwks:[[String:Any]]) throws -> (String,String) {
        let invalid = ChaoXiError.invalid("登录身份验证失败。")
        let parts = jwt.components(separatedBy: ".")
        guard parts.count == 3, let header = Data(url64: parts[0]), let payload = Data(url64: parts[1]),
              let signature = Data(url64: parts[2]),
              let fields = try JSONSerialization.jsonObject(with: header) as? [String:Any],
              fields["alg"] as? String == "RS256", let kid = fields["kid"] as? String,
              !kid.isEmpty, jwks.filter({ $0["kid"] as? String == kid }).count == 1,
              let jwk = jwks.first(where: { $0["kid"] as? String == kid && $0["kty"] as? String == "RSA" }),
              jwk["alg"] == nil || jwk["alg"] as? String == "RS256",
              jwk["use"] == nil || jwk["use"] as? String == "sig",
              let n = jwk["n"] as? String, let e = jwk["e"] as? String,
              let modulus = Data(url64: n), (256...1024).contains(modulus.count),
              let exponent = Data(url64: e), (1...8).contains(exponent.count) else { throw invalid }
        func der(_ tag: UInt8, _ bytes: Data) -> Data {
            let body = tag == 2 && (bytes.first ?? 0) >= 128 ? Data([0]) + bytes : bytes
            let count = body.count
            let length = count < 128 ? Data([UInt8(count)]) : count < 256
                ? Data([129, UInt8(count)]) : Data([130, UInt8(count / 256), UInt8(count % 256)])
            return Data([tag]) + length + body
        }
        let attrs = [kSecAttrKeyType as String: kSecAttrKeyTypeRSA, kSecAttrKeyClass as String: kSecAttrKeyClassPublic]
        guard let key = SecKeyCreateWithData(der(48, der(2, modulus) + der(2, exponent)) as CFData, attrs as CFDictionary, nil),
              SecKeyVerifySignature(key, .rsaSignatureMessagePKCS1v15SHA256,
                  Data((parts[0] + "." + parts[1]).utf8) as CFData, signature as CFData, nil),
              let claims = try JSONSerialization.jsonObject(with: payload) as? [String:Any],
              claims["iss"] as? String == issuer, claims["aud"] as? String == client,
              claims["nonce"] as? String == nonce,
              let exp = claims["exp"] as? Double, exp > Date().timeIntervalSince1970,
              let sub = claims["sub"] as? String, !sub.isEmpty else { throw invalid }
        return (sub, claims["email"] as? String ?? "ChatGPT")
    }
}
#endif
