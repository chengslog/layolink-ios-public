import Foundation

// Each write replaces the protected on-device archive atomically.
struct LocalArchive {
    let file: URL

    static func appData() throws -> Self {
        let root = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask, appropriateFor: nil, create: true)
        var name = "personal-v2.json"
        #if DEBUG && targetEnvironment(simulator)
            let args = ProcessInfo.processInfo.arguments
            if args.contains("-ChaoXiScreens"), let index = args.firstIndex(of: "-TestStorage"),
                args.indices.contains(index + 1),
                let uid = UUID(uuidString: args[index + 1])
            {
                name = "ui-" + uid.uuidString + ".json"
            }
        #endif
        return Self(
            file: root.appendingPathComponent("ChaoXi", isDirectory: true)
                .appendingPathComponent(name))
    }

    func open(sample: Snapshot, day: DayBoundary) throws -> Workspace {
        let manager = FileManager.default
        if manager.fileExists(atPath: file.path) {
            let local = try JSONDecoder().decode(LocalEdits.self, from: Data(contentsOf: file))
            return try Workspace(sample: sample, local: local, day: day)
        }
        let initial = try Workspace(sample: sample, day: day)
        try save(initial.local)
        return initial
    }

    func verify(_ expected: LocalEdits) throws {
        let saved = try JSONDecoder().decode(LocalEdits.self, from: Data(contentsOf: file))
        guard saved == expected else {
            throw ChaoXiError.invalid("本机写入复核失败，尚未确认同步。请先保留资料并重试。")
        }
    }

    func save(_ local: LocalEdits) throws {
        let parent = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        let bytes = try JSONEncoder().encode(local)
        #if os(iOS)
            try bytes.write(to: file, options: [.atomic, .completeFileProtection])
        #else
            try bytes.write(to: file, options: .atomic)
        #endif
    }

    @discardableResult
    func commit<Value>(_ model: inout Workspace, _ edit: (inout Workspace) throws -> Value) throws -> Value {
        var staged = model
        let result = try edit(&staged)
        guard staged.local != model.local else { return result }
        try save(staged.local)
        model = staged
        return result
    }
}
