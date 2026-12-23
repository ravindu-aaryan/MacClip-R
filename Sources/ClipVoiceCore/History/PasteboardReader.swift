import AppKit

/// The parts of the pasteboard that history needs; faked in tests.
@MainActor
public protocol PasteboardReading: AnyObject {
    var changeCount: Int { get }
    /// Union over all items. Does not read content.
    var types: Set<NSPasteboard.PasteboardType> { get }
    var accessBehavior: NSPasteboard.AccessBehavior { get }
    func readString() -> String?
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
}
