import SwiftUI
import UniformTypeIdentifiers

struct LocalDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.data, .json, .commaSeparatedText, .plainText] }
    static var writableContentTypes: [UTType] { readableContentTypes }
    var bytes: Data
    init(_ data: Data) { bytes = data }
    init(configuration: ReadConfiguration) throws {
        guard let bytes = configuration.file.regularFileContents else { throw ChaoXiError.invalid("无法读取这个文件。") }
        self.bytes = bytes
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: bytes)
    }
    static func read(_ url: URL, limit: Int) throws -> Data {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true, (values.fileSize ?? 0) <= limit else {
            throw ChaoXiError.invalid("文件太大，或不是常规文件。")
        }
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        guard let data = try input.read(upToCount: limit + 1), !data.isEmpty, data.count <= limit else {
            throw ChaoXiError.invalid("文件为空或超出限制。")
        }
        return data
    }
}
