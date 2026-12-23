import Foundation

/// The clipboard list: newest first, no duplicates, at most `limit` entries.
public struct HistoryList: Equatable, Sendable {
    public private(set) var items: [ClipItem]
    public private(set) var limit: Int

    private static let maximumLength = 1_000_000
    private static let maximumFiles = 100

    public init(items: [ClipItem] = [], limit: Int) {
        self.limit = max(limit, 0)
        self.items = Array(items.prefix(max(limit, 0)))
    }

    /// Returns false if the text was ignored (empty/whitespace only, or > 1_000_000 characters).
    @discardableResult
    public mutating func add(_ text: String, date: Date, sourceApp: String?) -> Bool {
        add(content: .text(text), date: date, sourceApp: sourceApp)
    }

    /// Adds an entry as number 1. The same content moves to the top and keeps its id.
    /// Returns false for ignored text or an empty file list. At most 100 files are kept.
    @discardableResult
    public mutating func add(content: ClipContent, date: Date, sourceApp: String?,
                             sourceBundleID: String? = nil) -> Bool {
        var content = content
        switch content {
        case .text(let text):
            guard text.contains(where: { !$0.isWhitespace }), text.count <= Self.maximumLength else { return false }
        case .files(let urls):
            guard !urls.isEmpty else { return false }
            content = .files(urls.prefix(Self.maximumFiles).map(\.absoluteURL))
        case .image:
            break
        }
        var id = UUID()
        if let index = items.firstIndex(where: { Self.isSameContent($0.content, content) }) {
            id = items.remove(at: index).id
        }
        items.insert(ClipItem(id: id, content: content, date: date, sourceApp: sourceApp,
                              sourceBundleID: sourceBundleID), at: 0)
        trim()
        return true
    }

    /// Equal text, equal file lists, or images with equal digests.
    public static func isSameContent(_ first: ClipContent, _ second: ClipContent) -> Bool {
        if case .image(let a) = first, case .image(let b) = second { return a.digest == b.digest }
        return first == second
    }

    public mutating func setLimit(_ limit: Int) {
        self.limit = max(limit, 0)
        trim()
    }

    public mutating func moveToTop(id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        let item = items.remove(at: index)
        items.insert(item, at: 0)
    }

    public mutating func remove(id: UUID) {
        items.removeAll { $0.id == id }
    }

    /// Removes entries last copied before `date`.
    mutating func removeOlder(than date: Date) {
        items.removeAll { $0.date < date }
    }

    public mutating func clear() {
        items.removeAll()
    }

    /// 1-based; 1 is the newest.
    public func item(number: Int) -> ClipItem? {
        guard number >= 1, number <= items.count else { return nil }
        return items[number - 1]
    }

    private mutating func trim() {
        if items.count > limit {
            items.removeLast(items.count - limit)
        }
    }
}
