import Foundation

func tr(_ key: String) -> String { NSLocalizedString(key, comment: "") }

struct InputFile: Codable {
    let name: String
    let data: Data

    static let fileLimit = 25 * 1024 * 1024
    static let batchLimit = 80 * 1024 * 1024
    static let extensions: Set<String> = ["p7m", "p7s", "xml", "pdf", "eml"]

    static func read(_ url: URL, name: String? = nil) throws -> InputFile {
        guard url.isFileURL else { throw CocoaError(.fileReadUnsupportedScheme) }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        var error: NSError?
        var result: Result<InputFile, Error>?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &error) { local in
            result = Result {
                let values = try local.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
                guard values.isRegularFile == true, (values.fileSize ?? 0) <= fileLimit else {
                    throw CocoaError(.fileReadTooLarge)
                }
                let bytes = try Data(contentsOf: local)
                guard bytes.count <= fileLimit else { throw CocoaError(.fileReadTooLarge) }
                return InputFile(name: name ?? url.lastPathComponent, data: bytes)
            }
        }
        if let error { throw error }
        guard let result else { throw CocoaError(.fileReadUnknown) }
        return try result.get()
    }
}

enum ShareInbox {
    static let group = "group.com.hgsldswk.p7mviewer"
    static func folder() throws -> URL {
        let fm = FileManager.default
        guard let root = fm.containerURL(forSecurityApplicationGroupIdentifier: group) else {
            throw CocoaError(.fileNoSuchFile)
        }
        var url = root.appendingPathComponent("Inbox", isDirectory: true)
        try fm.createDirectory(at: url, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try url.setResourceValues(values)
        return url
    }

    static func enqueue(_ count: Int, load: @MainActor (Int) async throws -> InputFile) async throws {
        guard (1...20).contains(count) else { throw CocoaError(.fileReadUnknown) }
        let fm = FileManager.default
        let root = try folder()
        let id = UUID().uuidString
        let stage = root.appendingPathComponent(id + ".partial", isDirectory: true)
        let ready = root.appendingPathComponent(id + ".batch", isDirectory: true)
        try fm.createDirectory(at: stage, withIntermediateDirectories: false)
        do {
            var names: [String] = []
            var size = 0
            for index in 0..<count {
                try Task.checkCancellation()
                let file = try await load(index)
                size += file.data.count
                guard file.data.count <= InputFile.fileLimit, size <= InputFile.batchLimit else {
                    throw CocoaError(.fileReadTooLarge)
                }
                try file.data.write(to: stage.appendingPathComponent(String(index)), options: .completeFileProtection)
                names.append(file.name)
            }
            try PropertyListEncoder().encode(names).write(to: stage.appendingPathComponent("names.plist"),
                                                          options: .completeFileProtection)
            try fm.moveItem(at: stage, to: ready)
        } catch {
            try? fm.removeItem(at: stage)
            throw error
        }
    }

    static func read(_ url: URL) throws -> [InputFile] {
        let decoder = PropertyListDecoder()
        if try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory != true {
            return try decoder.decode([InputFile].self, from: Data(contentsOf: url))
        }
        let manifest = try Data(contentsOf: url.appendingPathComponent("names.plist"))
        let names = try decoder.decode([String].self, from: manifest)
        guard (1...20).contains(names.count) else { throw CocoaError(.fileReadCorruptFile) }
        var size = 0
        return try names.enumerated().map { index, name in
            let bytes = try Data(contentsOf: url.appendingPathComponent(String(index)), options: .mappedIfSafe)
            size += bytes.count
            guard bytes.count <= InputFile.fileLimit, size <= InputFile.batchLimit else {
                throw CocoaError(.fileReadTooLarge)
            }
            return InputFile(name: name, data: bytes)
        }
    }

    static func pending() throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: folder(), includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "batch" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
}
