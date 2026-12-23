import AppKit

/// The parts of the pasteboard that history needs; faked in tests.
@MainActor
public protocol PasteboardReading: AnyObject {
    var changeCount: Int { get }
    /// Union over all items. Does not read content.
    var types: Set<NSPasteboard.PasteboardType> { get }
    var accessBehavior: NSPasteboard.AccessBehavior { get }
    func readString() -> String?
    /// The files on the pasteboard, as path URLs.
    func readFileURLs() -> [URL]
    /// PNG data if offered, else TIFF.
    func readImage() -> Data?
}

@MainActor
public final class GeneralPasteboardReader: PasteboardReading {
    public init() {}

    public var changeCount: Int { NSPasteboard.general.changeCount }

    public var types: Set<NSPasteboard.PasteboardType> {
        var result = Set(NSPasteboard.general.types ?? [])
        for item in NSPasteboard.general.pasteboardItems ?? [] {
            result.formUnion(item.types)
        }
        return result
    }

    public var accessBehavior: NSPasteboard.AccessBehavior { NSPasteboard.general.accessBehavior }

    public func readString() -> String? {
        NSPasteboard.general.string(forType: .string)
    }

    public func readFileURLs() -> [URL] {
        let objects = NSPasteboard.general.readObjects(forClasses: [NSURL.self],
                                                       options: [.urlReadingFileURLsOnly: true])
        // Finder may give "file reference" URLs, which mean nothing after a restart.
        return (objects as? [URL] ?? []).map { ($0 as NSURL).filePathURL ?? $0 }
    }

    public func readImage() -> Data? {
        NSPasteboard.general.data(forType: .png) ?? NSPasteboard.general.data(forType: .tiff)
    }
}
