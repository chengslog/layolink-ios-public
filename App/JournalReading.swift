import SwiftUI
import CryptoKit
import ImageIO
import UIKit

struct JournalReading: View {
    let block: JournalBlock
    var articleID: String?
    var size: CGFloat = 15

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
                .lineSpacing(5).textSelection(.enabled).fixedSize(horizontal: false, vertical: true).flexStart()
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
                                tableCell(rows[row][column], numeric: right[column], header: row == 0)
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
        let directory = try root()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let key = try JSONEncoder().encode([asset.address, asset.device, asset.epoch, asset.articleId, asset.path])
        let name = SHA256.hash(data: key).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent(name)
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
        let cacheFile = ArticleImageFile(url: try file(asset))
        let initial = generation
        guard let request else { return cacheFile.resolve(nil, decode: thumbnail) }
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
        guard generation == initial else { return nil }
        return cacheFile.resolve(response, decode: thumbnail)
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
    @State private var retry = 0
    var body: some View {
        let link = app.authorizationStopped ? nil : app.workspace.local.link
        let asset = ArticleAsset(link: link, articleId: articleID, path: path)
        Group {
            if let rendered, displayed == asset, asset != nil {
                Image(decorative: rendered, scale: 1).resizable().scaledToFit()
                    .accessibilityLabel(alt.nonempty ?? "文章配图")
            } else {
                VStack(spacing: 8) {
                    if loading { ProgressView() }
                    else {
                        Image(systemName: "photo")
                        Text(asset == nil ? "暂无可用图片" : "图片尚未同步或当前离线").cx(13)
                        if asset != nil && link?.enabled == true {
                            Button("重试") { retry += 1 }.cx(13, .medium).foregroundStyle(Color.action)
                        }
                    }
                }.frame(maxWidth: .infinity, minHeight: 94).foregroundStyle(Color.muted)
                    .background(Color.surfaceSoft, in: RoundedRectangle(cornerRadius: CXRadius.field))
            }
        }.task(id: asset) {
            rendered = nil
            loading = true
            defer { loading = false }
            guard let asset, !app.isPreview else { return }
            var request: URLRequest?
            if link?.enabled == true {
                guard let authenticated = try? asset.request(token: Secret.linkToken.read()) else { return }
                request = authenticated
            }
            let image = try? await JournalImageCache.shared.load(asset, request: request)
            if !Task.isCancelled { displayed = asset; rendered = image }
        }.id(retry)
    }
}
