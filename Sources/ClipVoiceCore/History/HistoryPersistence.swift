import Foundation

/// Reads and writes the history as JSON.
public struct HistoryPersistence: Sendable {
    private let fileURL: URL

    public init(fileURL: URL = AppPaths.historyFile) {
        self.fileURL = fileURL
    }

    /// Missing or corrupt file -> [].
    public func load() -> [ClipItem] {
        guard let data = try? Data(contentsOf: fileURL),
              let items = try? JSONDecoder().decode([ClipItem].self, from: data) else { return [] }
        return items
    }

    /// Writes a private temporary file, then renames it over the old one, so the content is
    /// never partial and never readable by other users.
    public func save(_ items: [ClipItem]) throws {
        let data = try JSONEncoder().encode(items)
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
