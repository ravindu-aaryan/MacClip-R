import Foundation

/// Reads and writes the history file.
public struct HistoryPersistence: Sendable {
    private let fileURL: URL
    private let sealer: any DataSealing

    public init(fileURL: URL = AppPaths.historyFile, sealer: any DataSealing = PlainSealer()) {
        self.fileURL = fileURL
        self.sealer = sealer
    }

    /// Missing file -> empty. Version 1 files (a plain array of text entries) are converted in memory
    /// and replaced at the next save. A file that cannot be read is moved to `unreadableURL`, not overwritten.
    public func load() -> HistoryArchive {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return HistoryArchive() }
        if let data = try? Data(contentsOf: fileURL), let plain = try? sealer.open(data), let archive = Self.decode(plain) { return archive }
        _ = rename(fileURL.path, unreadableURL.path)
        return HistoryArchive()
    }

    public var unreadableURL: URL {
        fileURL.deletingLastPathComponent().appendingPathComponent("history-unreadable.json", isDirectory: false)
    }

    private static func decode(_ data: Data) -> HistoryArchive? {
        let decoder = JSONDecoder()
        if let archive = try? decoder.decode(HistoryArchive.self, from: data) { return archive }
        guard let items = try? decoder.decode([ClipItem].self, from: data) else { return nil }
        return HistoryArchive(items: items)
    }

    /// Writes a private temporary file, then renames it over the old one, so the content is
    /// never partial and never readable by other users.
    public func save(_ archive: HistoryArchive) throws {
        let data = try sealer.seal(JSONEncoder().encode(archive))
        let manager = FileManager.default
        let folder = fileURL.deletingLastPathComponent()
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        let temporary = folder.appendingPathComponent(".history-\(UUID().uuidString).tmp", isDirectory: false)
        guard manager.createFile(atPath: temporary.path, contents: data,
                                 attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        guard rename(temporary.path, fileURL.path) == 0 else {
            try? manager.removeItem(at: temporary)
            throw CocoaError(.fileWriteUnknown)
        }
    }
}
