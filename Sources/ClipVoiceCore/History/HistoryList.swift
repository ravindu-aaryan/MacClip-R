import Foundation

/// The clipboard list: newest first, no duplicate texts, at most `limit` entries.
public struct HistoryList: Equatable, Sendable {
    public private(set) var items: [ClipItem]
    public private(set) var limit: Int

    private static let maximumLength = 1_000_000

    public init(items: [ClipItem] = [], limit: Int) {
        self.limit = max(limit, 0)
        self.items = Array(items.prefix(max(limit, 0)))
    }

    /// Returns false if the text was ignored (empty/whitespace only, or > 1_000_000 characters).
    @discardableResult
    public mutating func add(_ text: String, date: Date, sourceApp: String?) -> Bool {
        guard text.contains(where: { !$0.isWhitespace }), text.count <= Self.maximumLength else { return false }
        if let index = items.firstIndex(where: { $0.content == .text(text) }) {
            var item = items.remove(at: index)
            item.date = date
            item.sourceApp = sourceApp
            items.insert(item, at: 0)
        } else {
            items.insert(ClipItem(text: text, date: date, sourceApp: sourceApp), at: 0)
        }
        trim()
        return true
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
