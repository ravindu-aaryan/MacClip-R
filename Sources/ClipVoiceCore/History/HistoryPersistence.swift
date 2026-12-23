import Foundation

/// Reads and writes the history file.
public struct HistoryPersistence: Sendable {
    private let fileURL: URL
    let sealer: any DataSealing

    /// What reading the file gave.
    struct Contents: Sendable {
        var archive = HistoryArchive()
        /// The file is there but cannot be opened now. It must not be moved or replaced.
        var isLocked = false
        /// A readable file that is not sealed yet.
        var isPlain = false
    }

    public init(fileURL: URL = AppPaths.historyFile, sealer: any DataSealing = PlainSealer()) {
        self.fileURL = fileURL
        self.sealer = sealer
    }

    /// Missing file -> empty. Version 1 files (a plain array of text entries) are converted in memory
    /// and replaced at the next save. A plain file that cannot be understood is moved to `unreadableURL`,
    /// not overwritten. A sealed file that cannot be opened stays where it is.
    public func load() -> HistoryArchive {
        read(movingUnreadable: true).archive
    }

    func read(movingUnreadable: Bool) -> Contents {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return Contents() }
        guard var data = try? Data(contentsOf: fileURL) else { return Contents(isLocked: true) }
        let isSealed = data.starts(with: HistorySealedFormat.prefix)
        if isSealed {
            // A wrong key or a Keychain error is not a corrupt file.
            guard let opened = try? sealer.open(data), !opened.starts(with: HistorySealedFormat.prefix) else {
                return Contents(isLocked: true)
            }
            data = opened
        }
        if let archive = Self.decode(data) { return Contents(archive: archive, isPlain: !isSealed) }
        if movingUnreadable { _ = rename(fileURL.path, unreadableURL.path) }
        return Contents()
    }

    var hasSealedFiles: Bool {
        HistorySealedFormat.isSealedFile(fileURL) || HistorySealedFormat.isSealedFile(unreadableURL)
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
        // Once the history is sealed, no plain copy of it is left behind.
        if data.starts(with: HistorySealedFormat.prefix),
           !HistorySealedFormat.isSealedFile(unreadableURL) {
            try? manager.removeItem(at: unreadableURL)
        }
    }
}
