import Foundation
#if canImport(Security)
import Security
#endif

#if canImport(Security)
private extension Data {
    init?(url64: String) {
        guard !url64.isEmpty, url64.utf8.allSatisfy({
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95
        }) else { return nil }
        let cleaned = url64
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = cleaned.count % 4
        guard remainder != 1 else { return nil }
        let padded = cleaned + String(repeating: "=", count: (4 - remainder) % 4)
        self.init(base64Encoded: padded)
    }
}
#endif

enum PlanIdentity {
    static func numericClaim(_ value: Any?) -> Double? {
        if value is Bool { return nil }
        if let d = value as? Double { return d }
        if let i = value as? Int { return Double(i) }
        if let i64 = value as? Int64 { return Double(i64) }
        if let n = value as? NSNumber { return n.doubleValue }
        return nil
    }

    static func matchesAudience(_ claims: [String: Any], client: String) -> Bool {
        guard !client.isEmpty else { return false }
        if let azp = claims["azp"], azp as? String != client { return false }
        if let single = claims["aud"] as? String { return single == client }
        guard let list = claims["aud"] as? [String], list.contains(client),
              list.allSatisfy({ $0.nonempty != nil }) else { return false }
        return list.count == 1 || claims["azp"] as? String == client
    }

    static func validateClaims(
        _ claims: [String: Any], nonce: String, client: String, issuer: String,
        now: TimeInterval = Date().timeIntervalSince1970
    ) throws -> (String, String) {
        guard let rawIssuer = claims["iss"] as? String,
              rawIssuer == issuer else {
            throw ChaoXiError.invalid("登录身份验证失败（签发方不匹配）。")
        }
        guard matchesAudience(claims, client: client) else {
            throw ChaoXiError.invalid("登录身份验证失败（客户端受众不匹配）。")
        }
        guard claims["nonce"] as? String == nonce else {
            throw ChaoXiError.invalid("登录身份验证失败（随机校验码不匹配）。")
        }
        guard let exp = numericClaim(claims["exp"]), exp.isFinite, exp > now else {
            throw ChaoXiError.invalid("登录身份验证失败（身份令牌已过期）。")
        }
        guard let sub = (claims["sub"] as? String)?.nonempty else {
            throw ChaoXiError.invalid("登录身份验证失败（缺少账户标识）。")
        }
        let label = (claims["email"] as? String)?.nonempty
            ?? (claims["name"] as? String)?.nonempty
            ?? "ChatGPT"
        return (sub, label)
    }

    #if canImport(Security)
    static func verify(_ jwt:String, nonce:String, client:String, issuer:String, jwks:[[String:Any]]) throws -> (String,String) {
        let parts = jwt.components(separatedBy: ".")
        guard parts.count == 3, let header = Data(url64: parts[0]), let payload = Data(url64: parts[1]),
              let signature = Data(url64: parts[2]),
              let fields = try JSONSerialization.jsonObject(with: header) as? [String:Any] else {
            throw ChaoXiError.invalid("登录身份验证失败（身份令牌格式异常）。")
        }
        guard fields["alg"] as? String == "RS256", let kid = (fields["kid"] as? String)?.nonempty,
              jwks.filter({ $0["kid"] as? String == kid }).count == 1,
              let jwk = jwks.first(where: { $0["kid"] as? String == kid && $0["kty"] as? String == "RSA" }),
              jwk["alg"] == nil || jwk["alg"] as? String == "RS256",
              jwk["use"] == nil || jwk["use"] as? String == "sig",
              let n = jwk["n"] as? String, let e = jwk["e"] as? String,
              let modulus = Data(url64: n), (256...1024).contains(modulus.count),
              let exponent = Data(url64: e), (1...8).contains(exponent.count) else {
            throw ChaoXiError.invalid("登录身份验证失败（签名密钥未匹配）。")
        }
        func der(_ tag: UInt8, _ bytes: Data) -> Data {
            var content = bytes
            if tag == 2 {
                let stripped = bytes.drop(while: { $0 == 0 })
                content = stripped.isEmpty ? Data([0]) : Data(stripped)
                if (content.first ?? 0) >= 128 { content = Data([0]) + content }
            }
            let count = content.count
            let length = count < 128 ? Data([UInt8(count)]) : count < 256
                ? Data([129, UInt8(count)]) : Data([130, UInt8(count / 256), UInt8(count % 256)])
            return Data([tag]) + length + content
        }
        let attrs = [kSecAttrKeyType as String: kSecAttrKeyTypeRSA, kSecAttrKeyClass as String: kSecAttrKeyClassPublic]
        guard let key = SecKeyCreateWithData(der(48, der(2, modulus) + der(2, exponent)) as CFData, attrs as CFDictionary, nil),
              SecKeyVerifySignature(key, .rsaSignatureMessagePKCS1v15SHA256,
                  Data((parts[0] + "." + parts[1]).utf8) as CFData, signature as CFData, nil) else {
            throw ChaoXiError.invalid("登录身份验证失败（公钥签名校验未通过）。")
        }
        guard let claims = try JSONSerialization.jsonObject(with: payload) as? [String:Any] else {
            throw ChaoXiError.invalid("登录身份验证失败（身份令牌载荷无效）。")
        }
        return try validateClaims(claims, nonce: nonce, client: client, issuer: issuer)
    }
    #endif
}
