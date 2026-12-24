import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

struct PhoneRelease: Decodable {
    let version: String
    let build: Int
    let notes: String
    let sourceURL: URL
    let downloadURL: URL

    enum Route: String { case install, source }
    func destination(_ route: Route) -> URL? {
        var components = URLComponents()
        components.scheme = "sidestore"
        components.host = route.rawValue
        let target = route == .install ? downloadURL : sourceURL
        components.queryItems = [URLQueryItem(name: "url", value: target.absoluteString)]
        return components.url
    }

    private static func components(_ value: String) throws -> [Int] {
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...3).contains(parts.count) else { throw LinkAPI.invalid }
        var numbers = try parts.map { part -> Int in
            guard !part.isEmpty, part.utf8.allSatisfy({ (48...57).contains($0) }),
                  let number = Int(part) else { throw LinkAPI.invalid }
            return number
        }
        while numbers.count < 3 { numbers.append(0) }
        return numbers
    }

    func isNewer(than installed: String, build current: Int) throws -> Bool {
        guard build > 0, current > 0 else { throw LinkAPI.invalid }
        let here = try Self.components(installed)
        let there = try Self.components(version)
        return here == there ? build > current : here.lexicographicallyPrecedes(there)
    }

    static func request(base: URL, token: String) -> URLRequest {
        var request = URLRequest(url: base.appendingPathComponent("api/apps/layolink/latest"), timeoutInterval: 12)
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        return request
    }

    static func parse(_ result: HTTPResult, base: URL, token: String) throws -> Self? {
        if result.status == 204 { return nil }
        guard result.status == 200 else { throw LinkAPI.invalid }
        let release = try JSONDecoder().decode(Self.self, from: result.data)
        for url in [release.sourceURL, release.downloadURL] {
            let checked = try HTTPSClient.address(url.absoluteString, allowQuery: true)
            guard checked.host?.lowercased() == base.host?.lowercased(),
                  (checked.port ?? 443) == (base.port ?? 443),
                  !(checked.absoluteString.removingPercentEncoding ?? checked.absoluteString).contains(token)
            else { throw LinkAPI.invalid }
        }
        guard !release.notes.contains(token) else { throw LinkAPI.invalid }
        return release
    }
}
