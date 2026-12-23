import XCTest
@testable import ClipVoiceCore

final class HistoryListTests: XCTestCase {
    private let date = Date(timeIntervalSince1970: 1000)

    private func list(_ texts: [String], limit: Int = 10) -> HistoryList {
        var list = HistoryList(limit: limit)
        for text in texts { list.add(text, date: date, sourceApp: nil) }
        return list
    }

    func testNumberingStartsAtNewest() {
        let history = list(["a", "b", "c"])
        XCTAssertEqual(history.item(number: 1)?.text, "c")
        XCTAssertEqual(history.item(number: 3)?.text, "a")
        XCTAssertNil(history.item(number: 0))
        XCTAssertNil(history.item(number: 4))
    }

    func testDuplicateMovesToTopKeepingID() {
        var history = list(["a", "b"])
        let id = history.items[1].id
        let later = Date(timeIntervalSince1970: 2000)
        XCTAssertTrue(history.add("a", date: later, sourceApp: "Notes"))
        XCTAssertEqual(history.items.map(\.text), ["a", "b"])
        XCTAssertEqual(history.items[0].id, id)
        XCTAssertEqual(history.items[0].date, later)
        XCTAssertEqual(history.items[0].sourceApp, "Notes")
    }

    func testIgnoresBlankAndHugeText() {
        var history = HistoryList(limit: 10)
        XCTAssertFalse(history.add("", date: date, sourceApp: nil))
        XCTAssertFalse(history.add(" \n\t", date: date, sourceApp: nil))
        XCTAssertFalse(history.add(String(repeating: "x", count: 1_000_001), date: date, sourceApp: nil))
        XCTAssertTrue(history.items.isEmpty)
    }

    func testLimit() {
        var history = list(["a", "b", "c"], limit: 2)
        XCTAssertEqual(history.items.map(\.text), ["c", "b"])
        history.setLimit(1)
        XCTAssertEqual(history.items.map(\.text), ["c"])
        XCTAssertEqual(HistoryList(items: list(["a", "b"]).items, limit: 1).items.map(\.text), ["b"])
    }

    func testMoveToTopRemoveAndClear() {
        var history = list(["a", "b", "c"])
        history.moveToTop(id: history.items[2].id)
        XCTAssertEqual(history.items.map(\.text), ["a", "c", "b"])
        history.remove(id: history.items[1].id)
        XCTAssertEqual(history.items.map(\.text), ["a", "b"])
        history.clear()
        XCTAssertTrue(history.items.isEmpty)
    }
}
