import SwiftUI
import CryptoKit
import ImageIO
import UIKit

struct JournalReading: View {
    let block: JournalBlock
    var articleID: String?
    var size: CGFloat = 15.5
    @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1
    @Environment(\.cxLargerText) private var large
    @Environment(\.cxSmallerText) private var small
    private var paragraphSpacing: CGFloat {
        let points = size * scale * (large ? 1.10 : small ? 0.93 : 1)
        return max(0, points * 1.65 - UIFont.systemFont(ofSize: points).lineHeight)
    }

    private func rich(_ source: String) -> Text {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        // Some saved clippings end their bold label with a space inside the final **.
        let clean = source.replacingOccurrences(of: #"\*\*([^*\n]+?) +\*\*"#, with: "**$1** ", options: .regularExpression)
        guard var value = try? AttributedString(markdown: clean, options: options) else { return Text(verbatim: source) }
        let remove = value.runs.compactMap { run -> Range<AttributedString.Index>? in
            guard let url = run.link, JournalBlock.webURL(url.absoluteString) == nil else { return nil }
            return run.range
        }
        for range in remove.reversed() { value[range].link = nil }
        return Text(value)
    }

    private func tableCell(_ value: String, numeric: Bool, header: Bool) -> some View {
        rich(value).cx(size - 1, header ? .semibold : .regular)
            .monospacedDigit().foregroundStyle(header ? Color.deep : Color.bodyText)
            .multilineTextAlignment(numeric ? .trailing : .leading)
            .frame(width: numeric ? 122 : 146, alignment: numeric ? .trailing : .leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 10).padding(.vertical, 9)
    }

    @ViewBuilder var body: some View {
        switch block {
        case .code(let text):
            Text(verbatim: text).font(.system(.body, design: .monospaced)).textSelection(.enabled).flexStart()
        case .paragraph(let text):
            rich(text).cx(size).foregroundStyle(Color.bodyText).tint(Color.action)
                .lineSpacing(paragraphSpacing).textSelection(.enabled).fixedSize(horizontal: false, vertical: true).flexStart()
        case .heading(let text):
            rich(text).cx(size + 2, .bold).foregroundStyle(Color.deep).textSelection(.enabled).flexStart()
        case .picture(let alt, let path):
            JournalPicture(articleID: articleID, path: path, alt: alt)
        case .table(let rows, let right):
            ScrollView(.horizontal) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(rows.indices, id: \.self) { row in
                        HStack(alignment: .firstTextBaseline, spacing: 0) {
                            ForEach(rows[row].indices, id: \.self) { column in
                                let title = rows[0].indices.contains(column) ? rows[0][column] : ""
                                tableCell(rows[row][column], numeric: right.indices.contains(column) && right[column], header: row == 0)
                                    .accessibilityLabel(row == 0 || title.isEmpty ? rows[row][column] : title + "，" + rows[row][column])
                                    .accessibilityAddTraits(row == 0 ? .isHeader : [])
                            }
                        }.background(row == 0 ? Color.surfaceTint : Color.clear)
                    }
                }.textSelection(.enabled).tint(Color.action)
            }.background(Color.surfaceSoft, in: RoundedRectangle(cornerRadius: CXRadius.field))
                .clipShape(RoundedRectangle(cornerRadius: CXRadius.field)).cxID("journal.table")
        }
    }
}

actor JournalImageCache {
    static let shared = JournalImageCache()
    private func root() throws -> URL {
        try FileManager.default.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("InvestmentImages", isDirectory: true)
    }
    private var generation = 0
    func clear() {
        generation += 1
        if let directory = try? root() { try? FileManager.default.removeItem(at: directory) }
    }
    private func file(_ asset: ArticleAsset) throws -> URL {
        try cacheFile(key: ["article", asset.address, asset.device, asset.epoch, asset.articleId, asset.path])
    }
    private func file(_ asset: TaskAsset) throws -> URL {
        try cacheFile(key: ["task", asset.address, asset.device, asset.epoch, asset.taskId, asset.path])
    }
    private func cacheFile(key parts: [String]) throws -> URL {
        let directory = try root()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let key = try JSONEncoder().encode(parts)
        let name = SHA256.hash(data: key).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent(name)
    }
    struct Outcome: Sendable {
        let image: CGImage?
        let status: Int?
    }
    private func thumbnail(_ bytes: Data) -> CGImage? {
        guard bytes.count <= ArticleAsset.limit,
              let source = CGImageSourceCreateWithData(bytes as CFData, nil),
              let type = CGImageSourceGetType(source),
              ["public.jpeg", "public.png", "com.compuserve.gif", "org.webmproject.webp"].contains(type as String),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0, width <= 60000000 / height else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 2048
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
    func load(_ asset: ArticleAsset, request: URLRequest?) async throws -> CGImage? {
        try await fetch(url: file(asset), request: request).image
    }
    func fetch(_ asset: ArticleAsset, request: URLRequest?) async throws -> Outcome {
        try await fetch(url: file(asset), request: request)
    }
    func fetch(_ asset: TaskAsset, request: URLRequest?) async throws -> Outcome {
        try await fetch(url: file(asset), request: request)
    }
    private func fetch(url: URL, request: URLRequest?) async throws -> Outcome {
        let cacheFile = ArticleImageFile(url: url)
        let initial = generation
        guard let request else { return Outcome(image: cacheFile.resolve(nil, decode: thumbnail), status: nil) }
        let response: HTTPResult?
        do { response = try await HTTPSClient.shared.perform(request, limit: ArticleAsset.limit) }
        catch let error as URLError {
            switch error.code {
            case .notConnectedToInternet, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed,
                 .timedOut, .networkConnectionLost, .dataNotAllowed: response = nil
            default: throw error
            }
        }
        try Task.checkCancellation()
        guard generation == initial else { return Outcome(image: nil, status: nil) }
        return Outcome(image: cacheFile.resolve(response, decode: thumbnail), status: response?.status)
    }
}

private struct FullscreenPictureSheet: View {
    let image: CGImage
    let caption: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ZStack {
                Color.surfaceSoft.ignoresSafeArea()
                ScrollView([.horizontal, .vertical], showsIndicators: false) {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: .infinity)
                        .padding(16)
                }
            }
            .navigationTitle(caption)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}

// Give each image a local transition source and restore VoiceOver to the same paragraph.
private struct PicturePreview: View {
    let image: CGImage
    let caption: String
    var maxHeight: CGFloat? = nil
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Namespace private var transition
    @State private var expanded = false
    @AccessibilityFocusState private var focused: Bool

    private var preview: some View {
        Button { expanded = true } label: {
            Image(decorative: image, scale: 1).resizable().scaledToFit()
                .frame(maxWidth: .infinity, maxHeight: maxHeight, alignment: .leading)
                .clipShape(RoundedRectangle(cornerRadius: CXRadius.badge, style: .continuous))
        }
        .accessibilityLabel(caption).accessibilityHint("轻点查看大图")
        .accessibilityFocused($focused)
    }
    var body: some View {
        Group {
            if #available(iOS 18, *), !reduced {
                preview.matchedTransitionSource(id: "picture", in: transition)
            } else { preview }
        }
        .fullScreenCover(isPresented: $expanded, onDismiss: { focused = true }) {
            let picture = FullscreenPictureSheet(image: image, caption: caption)
            if #available(iOS 18, *), !reduced {
                picture.navigationTransition(.zoom(sourceID: "picture", in: transition))
            } else { picture }
        }
    }
}

private struct JournalPicture: View {
    @Environment(AppStore.self) private var app
    let articleID: String?
    let path: String
    let alt: String
    @State private var rendered: CGImage?
    @State private var displayed: ArticleAsset?
    @State private var loading = true
    @State private var statusCode: Int?
    @State private var retry = 0
    var body: some View {
        let link = app.authorizationStopped ? nil : app.workspace.local.link
        let asset = ArticleAsset(link: link, articleId: articleID, path: path)
        let caption = alt.nonempty ?? "文章配图"
        Group {
            if let rendered, displayed == asset, asset != nil {
                PicturePreview(image: rendered, caption: caption)
            } else {
                VStack(spacing: 8) {
                    if loading { ProgressView() }
                    else {
                        Image(systemName: "photo")
                        Text(placeholderMessage(asset: asset, link: link)).cx(13)
                            .multilineTextAlignment(.center).padding(.horizontal, 12)
                        if asset != nil && link?.enabled == true {
                            Button("重试") { retry += 1 }.cx(13, .medium).foregroundStyle(Color.action).hitArea(44, 44)
                        }
                    }
                }.frame(maxWidth: .infinity, minHeight: 94).foregroundStyle(Color.muted)
                    .background(Color.surfaceSoft, in: RoundedRectangle(cornerRadius: CXRadius.field))
            }
        }.task(id: asset) {
            rendered = nil
            statusCode = nil
            loading = true
            defer { loading = false }
            guard let asset, !app.isPreview else { return }
            let request: URLRequest? = link?.enabled == true
                ? (try? asset.request(token: Secret.linkToken.read()))
                : nil
            if let outcome = try? await JournalImageCache.shared.fetch(asset, request: request), !Task.isCancelled {
                displayed = asset
                rendered = outcome.image
                statusCode = outcome.status
            }
        }.id(retry)
    }

    private func placeholderMessage(asset: ArticleAsset?, link: LinkState?) -> String {
        if asset == nil {
            if ArticleAsset.valid(JournalBlock.cleanImageDestination(path)) {
                return ArticleAsset.failureMessage(status: nil, paired: false, enabled: false)
            }
            return "暂无可用图片"
        }
        return ArticleAsset.failureMessage(
            status: statusCode, paired: link != nil, enabled: link?.enabled == true)
    }
}

struct TaskNotePicture: View {
    @Environment(AppStore.self) private var app
    let taskID: String
    let image: TaskNoteImage
    @State private var rendered: CGImage?
    @State private var displayed: TaskAsset?
    @State private var loading = true
    @State private var statusCode: Int?
    @State private var retry = 0

    var body: some View {
        let link = app.authorizationStopped ? nil : app.workspace.local.link
        let asset = TaskAsset(link: link, taskId: taskID, path: image.path)
        let caption = image.alt.nonempty ?? "待办图片"
        Group {
            if let rendered, displayed == asset, asset != nil {
                PicturePreview(image: rendered, caption: caption, maxHeight: 220)
            } else {
                HStack(spacing: 10) {
                    if loading {
                        ProgressView().frame(width: 24, height: 24)
                    } else {
                        Image(systemName: "photo")
                            .font(.system(size: 16))
                            .foregroundStyle(Color.muted)
                            .frame(width: 28, height: 28)
                            .background(Color.surfaceControl, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(caption).cx(13, .medium).foregroundStyle(Color.deep).lineLimit(1)
                        Text(loading ? "正在加载图片…" : placeholderMessage(asset: asset, link: link))
                            .cx(12).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
                    }.flexStart()
                    if !loading && asset != nil && link?.enabled == true {
                        Button("重试") { retry += 1 }
                            .cx(12, .semibold).foregroundStyle(Color.action).hitArea(44, 44)
                    }
                }
                .padding(.horizontal, 11).padding(.vertical, 9)
                .background(Color.surfaceSoft, in: RoundedRectangle(cornerRadius: CXRadius.badge, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: CXRadius.badge, style: .continuous)
                        .stroke(Color.hair, lineWidth: 0.7)
                }
            }
        }
        .cxID("task.image." + image.path)
        .task(id: asset) {
            rendered = nil
            statusCode = nil
            loading = true
            defer { loading = false }
            guard let asset, !app.isPreview else { return }
            let request: URLRequest? = link?.enabled == true
                ? (try? asset.request(token: Secret.linkToken.read()))
                : nil
            if let outcome = try? await JournalImageCache.shared.fetch(asset, request: request), !Task.isCancelled {
                displayed = asset
                rendered = outcome.image
                statusCode = outcome.status
            }
        }
        .id(retry)
    }

    private func placeholderMessage(asset: TaskAsset?, link: LinkState?) -> String {
        if asset == nil {
            if ArticleAsset.valid(JournalBlock.cleanImageDestination(image.path)) {
                return ArticleAsset.failureMessage(status: nil, paired: false, enabled: false, isTask: true)
            }
            return "暂不支持显示此图片路径"
        }
        return ArticleAsset.failureMessage(
            status: statusCode, paired: link != nil, enabled: link?.enabled == true, isTask: true)
    }
}
