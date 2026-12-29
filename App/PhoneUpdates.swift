import SwiftUI
import UIKit

@MainActor @Observable
final class PhoneUpdates {
    var checking = false
    var status = ""
    var summary: String {
        if checking { return "检查中" }
        if let release { return "可更新至 \(release.version)" }
        if status == "已是最新版本。" { return "已是最新" }
        if status.hasPrefix("请先") { return "未配对" }
        if status.hasPrefix("无法") { return "检查失败" }
        return status.isEmpty ? "尚未检查" : "暂无更新"
    }
    var showing = false
    var release: PhoneRelease?
    private var nextAttempt = Date.distantPast
    private var lastAddress = ""
    private let defaults = UserDefaults.standard

    func check(_ app: AppStore, manual: Bool = false) async {
        guard !checking, !showing else { return }
        guard let link = app.workspace.local.link, link.enabled else {
            if manual { status = "请先在「同步与数据」配对并启用 NAS。" }
            return
        }
        guard app.testClock == nil else { return }
        guard manual || (app.canRefresh && app.message == nil &&
                         (lastAddress != link.address || Date() >= nextAttempt)) else { return }
        checking = true
        defer { checking = false }
        lastAddress = link.address
        nextAttempt = Date().addingTimeInterval(900)
        status = ""
        release = nil
        do {
            let token = try Secret.linkToken.read()
            let base = try LinkAPI.pairedBase(link.address, token: token)
            let response = try await HTTPSClient.shared.perform(
                PhoneRelease.request(base: base, token: token), limit: 64 * 1024)
            guard let current = app.workspace.local.link, current.enabled,
                  current.address == link.address, current.device == link.device else { return }
            if response.status == 404 || response.status == 405 {
                if manual { status = "此 NAS 暂不支持在线更新，可手动导入 IPA。" }
                return
            }
            guard let item = try PhoneRelease.parse(response, base: base, token: token) else {
                if manual { status = "NAS 暂无发布版本。" }
                return
            }
            guard let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
                  let number = Bundle.main.infoDictionary?["CFBundleVersion"] as? String,
                  let build = Int(number) else { throw LinkAPI.invalid }
            guard try item.isNewer(than: version, build: build) else {
                status = "已是最新版本。"
                return
            }
            if !manual && defaults.string(forKey: "deferredVersion") == key(item)
                && defaults.double(forKey: "deferredUntil") > Date().timeIntervalSince1970 { return }
            guard UIApplication.shared.applicationState == .active, app.message == nil,
                  manual ? app.path.last == .settings : app.canRefresh else {
                nextAttempt = .distantPast
                return
            }
            release = item
            showing = true
        } catch {
            if manual { status = "无法检查更新，请核对 NAS 连接、配对和版本信息。" }
        }
    }

    private func key(_ item: PhoneRelease) -> String { "\(item.version)-\(item.build)" }

    func postpone() {
        guard let release else { return }
        defaults.set(key(release), forKey: "deferredVersion")
        defaults.set(Date().addingTimeInterval(86400).timeIntervalSince1970, forKey: "deferredUntil")
        self.release = nil
    }
}

struct UpdateSheet: View {
    let item: PhoneRelease
    @Environment(\.dismiss) private var dismiss
    @State private var unavailable = false
    @State private var copied = false

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color.canvasEdge, Color.canvasCenter, Color.canvasEdge],
                startPoint: .top, endPoint: .bottom
            )
            .ignoresSafeArea()

            VStack(spacing: 0) {
                ZStack {
                    Text("叠应 \(item.version)（\(item.build)）")
                        .cx(16, .semibold)
                        .foregroundStyle(Color.ink)
                        .lineLimit(1).minimumScaleFactor(0.8)
                        .padding(.horizontal, 78)
                        .accessibilityAddTraits(.isHeader)

                    HStack {
                        Button { dismiss() } label: {
                            Text("稍后")
                                .cx(13.5, .medium)
                                .foregroundStyle(Color.action)
                                .padding(.horizontal, 12)
                                .frame(minHeight: 32)
                                .background(Color.glassPillFill, in: Capsule())
                                .overlay { Capsule().stroke(Color.hair, lineWidth: 0.5) }
                                .frame(minWidth: 44, minHeight: 44, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .cxID("updates.later")
                        Spacer()
                    }
                    .padding(.horizontal, 14)
                }
                .frame(minHeight: 52)
                .background { TopBarSurface() }
                .overlay(alignment: .bottom) { Rectangle().fill(Color.hair).frame(height: 0.5) }

                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        OptionGroup("更新说明") {
                            Text(verbatim: item.notes.isEmpty ? "此版本未提供说明。" : item.notes)
                                .cx(14.5)
                                .foregroundStyle(Color.ink)
                                .lineSpacing(4)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.vertical, 12)
                        }

                        VStack(alignment: .leading, spacing: 8) {
                            Footnote("请先备份并连接 LocalDevVPN，再在 SideStore 确认安装。请勿卸载旧版。")
                            SettingsButton(title: "立即更新", role: .primary) { open(.install) }
                                .cxID("updates.install")
                            SettingsButton(title: "添加到 SideStore 源", role: .secondary) { open(.source) }
                        }

                        OptionGroup("无法跳转？") {
                            if unavailable {
                                VStack(alignment: .leading, spacing: 8) {
                                    Text("未能打开 SideStore。请先安装并完成配对，或手动导入安装包。")
                                        .cx(13).foregroundStyle(Color.warn)
                                        .fixedSize(horizontal: false, vertical: true)
                                    Link(destination: URL(string: "https://docs.sidestore.io/docs/installation/install")!) {
                                        SettingRow("", .action, "SideStore 安装指南") {
                                            Mark("ChevronRight", CXIcon.chevron, .fog)
                                        }
                                    }
                                }
                                .padding(.top, 10)
                                SettingsDivider(inset: false)
                            }
                            Button {
                                UIPasteboard.general.setItems(
                                    [["public.utf8-plain-text": item.sourceURL.absoluteString]],
                                    options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(300)]
                                )
                                copied = true
                            } label: {
                                SettingRow("copy18", .action, copied ? "已复制，请在 Sources 中添加" : "复制源地址") {
                                    Mark("ChevronRight", CXIcon.chevron, .fog)
                                }
                            }
                            SettingsDivider()
                            Link(destination: item.downloadURL) {
                                SettingRow("import18", .action, "下载 IPA，在 My Apps 点 + 导入") {
                                    Mark("ChevronRight", CXIcon.chevron, .fog)
                                }
                            }
                        }
                    }
                    .pageMargins()
                    .padding(.vertical, 16)
                }
                .scrollIndicators(.hidden)
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.ink)
    }

    private func open(_ route: PhoneRelease.Route) {
        guard let url = item.destination(route), UIApplication.shared.canOpenURL(url) else {
            unavailable = true
            return
        }
        UIApplication.shared.open(url, options: [:]) { opened in unavailable = !opened }
    }
}
