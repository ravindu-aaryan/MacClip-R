import Foundation

/// PNG files of images in the history, named "<uuid>.png", mode 0600, in a 0700 folder.
/// Used off the main thread.
public struct HistoryImageStore: Sendable {
    /// The one `HistoryStore` was created with, so that windows read images the same way.
    @MainActor public static var current = HistoryImageStore()

    private let folder: URL
    private let sealer: any DataSealing

    public init(folder: URL = AppPaths.historyImagesFolder, sealer: any DataSealing = PlainSealer()) {
        self.folder = folder
        self.sealer = sealer
    }

    /// Returns the new file's name.
    public func save(png: Data) throws -> String {
        let data = try sealer.seal(png)
        let manager = FileManager.default
        try manager.createDirectory(at: folder, withIntermediateDirectories: true,
                                    attributes: [.posixPermissions: 0o700])
        try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        let name = UUID().uuidString + ".png"
        let path = folder.appendingPathComponent(name, isDirectory: false).path
        guard manager.createFile(atPath: path, contents: data, attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        return name
    }

    public func load(_ fileName: String) throws -> Data {
        guard !fileName.isEmpty, !fileName.contains("/"), !fileName.contains("..") else {
            throw CocoaError(.fileReadInvalidFileName)
        }
        return try sealer.open(Data(contentsOf: folder.appendingPathComponent(fileName, isDirectory: false)))
    }

    public func removeAll(except fileNames: Set<String>) {
        let manager = FileManager.default
        let stored = (try? manager.contentsOfDirectory(atPath: folder.path)) ?? []
        for name in stored where name.hasSuffix(".png") && !fileNames.contains(name) {
            try? manager.removeItem(at: folder.appendingPathComponent(name, isDirectory: false))
        }
    }

    var containsSealedFiles: Bool {
        fileURLs().contains(where: HistorySealedFormat.isSealedFile)
    }

    /// Re-writes files from before encryption. A file that fails stays as it was.
    func sealPlainFiles() {
        let manager = FileManager.default
        for url in fileURLs() where !HistorySealedFormat.isSealedFile(url) {
            guard let data = try? Data(contentsOf: url), let sealed = try? sealer.seal(data),
                  sealed.starts(with: HistorySealedFormat.prefix) else { continue }
            let temporary = folder.appendingPathComponent(".image-\(UUID().uuidString).tmp", isDirectory: false)
            guard manager.createFile(atPath: temporary.path, contents: sealed,
                                     attributes: [.posixPermissions: 0o600]),
                  rename(temporary.path, url.path) == 0 else {
                try? manager.removeItem(at: temporary)
                continue
            }
        }
    }

    private func fileURLs() -> [URL] {
        let stored = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return stored.filter { $0.hasSuffix(".png") }
            .map { folder.appendingPathComponent($0, isDirectory: false) }
    }

    /// Bytes on disk; 0 if the file is missing.
    func size(of fileName: String) -> Int {
        let path = folder.appendingPathComponent(fileName, isDirectory: false).path
        let attributes = try? FileManager.default.attributesOfItem(atPath: path)
        return (attributes?[.size] as? NSNumber)?.intValue ?? 0
    }
}
