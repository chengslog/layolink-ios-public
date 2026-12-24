import Foundation

struct LinkProgress: Decodable, Equatable {
    struct Device: Decodable, Equatable, Identifiable {
        let id: String
        let role: String
        let presence: String
        let verified: Int?

        func summary(at head: Int) -> String {
            let online = presence == "online" ? "在线" : presence == "offline" ? "离线" : "未见上线"
            guard let verified else { return online + " · 未确认" }
            return online + " · 已确认 \(verified)" + (verified < head ? " · 落后 \(head - verified) 批" : "")
        }
    }
    let rev: Int
    let devices: [Device]

    static func decode(_ data: Data, state: LinkState, writing: Bool) throws -> Self {
        let report = try JSONDecoder().decode(Self.self, from: data)
        guard report.rev >= state.rev,
              Set(report.devices.map(\.id)).count == report.devices.count,
              report.devices.allSatisfy({ !$0.id.isEmpty && ($0.verified.map { $0 > 0 && $0 <= report.rev } ?? true) }),
              let me = report.devices.first(where: { $0.id == state.device && $0.role == "editor" }),
              !writing || (report.rev == state.rev && me.verified == state.rev) else { throw LinkAPI.invalid }
        return report
    }
}

enum LinkExtensionError: Error {
    case legacy, advanced, unauthorized, reset
}

extension LinkAPI {
    func extensionData(_ method: String, _ body: Object) async throws -> Data {
        let response = try await send(method, Self.json(body))
        switch response.status {
        case 403, 404: throw LinkExtensionError.legacy
        case 401: throw LinkExtensionError.unauthorized
        case 410: throw LinkExtensionError.reset
        case 409: throw LinkExtensionError.advanced
        default: return try response.checked()
        }
    }

    func watch(_ state: LinkState) async throws -> Int {
        struct Head: Decodable { let rev: Int }
        let data = try await extensionData("watch", ["epoch": state.epoch, "rev": state.rev])
        let head = try JSONDecoder().decode(Head.self, from: data)
        guard head.rev >= state.rev else { throw LinkAPI.invalid }
        return head.rev
    }

    func receipts(_ state: LinkState, writing: Bool) async throws -> LinkProgress {
        var body: Object = ["epoch": state.epoch]
        if writing {
            guard state.rev > 0, state.verified == state.rev, state.pending == nil,
                  !state.dirty, state.unresolved != true else { throw Self.invalid }
            body["verified"] = state.rev
            body["cursor"] = state.cursor
        }
        let data = try await extensionData("receipts", body)
        return try LinkProgress.decode(data, state: state, writing: writing)
    }
}

extension AppStore {
    func readProgress(_ api: LinkAPI, confirm: Bool) async throws {
        guard let link = workspace.local.link, link.enabled, !linkBusy else { return }
        let write = confirm && link.rev > 0 && link.verified == link.rev && !link.dirty &&
            link.pending == nil && link.unresolved != true && linkConflicts.isEmpty
        if write { try disk.verify(workspace.local) }
        let summary = try await api.receipts(link, writing: write)
        guard workspace.local.link == link, !Task.isCancelled else { return }
        linkProgress = summary
        if summary.rev > link.rev { throw LinkExtensionError.advanced }
    }
}
