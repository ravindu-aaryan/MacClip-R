import AppKit
import XCTest
@testable import ClipVoiceCore

@MainActor
private final class FakePasteboard: PasteboardReading {
    var changeCount = 0
    var types: Set<NSPasteboard.PasteboardType> = []
    var accessBehavior: NSPasteboard.AccessBehavior = .alwaysAllow
    var string: String?
    var reads = 0

    func readString() -> String? {
        reads += 1
        return string
    }

    func copy(_ text: String, extra: Set<NSPasteboard.PasteboardType> = []) {
        changeCount += 1
        string = text
        types = extra.union([.string])
    }
}

@MainActor
final class HistoryStoreTests: XCTestCase {
    private struct Fixture {
        let store: HistoryStore
        let pasteboard: FakePasteboard
        let settings: AppSettings
        let persistence: HistoryPersistence
        let file: URL
    }

    private func makeFixture() throws -> Fixture {
        let suite = "ClipVoiceHistoryTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        addTeardownBlock {
            UserDefaults.standard.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: folder)
        }
        let file = folder.appendingPathComponent("history.json")
        let persistence = HistoryPersistence(fileURL: file)
        let pasteboard = FakePasteboard()
        let settings = AppSettings(defaults: defaults)
        let store = HistoryStore(settings: settings, persistence: persistence, pasteboard: pasteboard)
        return Fixture(store: store, pasteboard: pasteboard, settings: settings,
                       persistence: persistence, file: file)
    }

    func testCapturesEachChangeOnce() throws {
        let f = try makeFixture()
        f.pasteboard.copy("old")
        f.store.start()
        f.store.captureNow(userInitiated: false)
        XCTAssertTrue(f.store.model.items.isEmpty)

        f.pasteboard.copy("one")
        f.store.captureNow(userInitiated: false)
        f.store.captureNow(userInitiated: true)
        f.pasteboard.copy("two")
        f.store.captureNow(userInitiated: false)
        XCTAssertEqual(f.store.model.items.map(\.text), ["two", "one"])
        XCTAssertEqual(f.store.item(number: 2)?.text, "one")
        XCTAssertEqual(f.pasteboard.reads, 2)
        f.store.stop()
    }

    func testSkippedMarkersAreNeverRead() throws {
        let f = try makeFixture()
        // Includes ClipVoice's own write marker.
        for marker in PasteboardMarkers.skipped {
            f.pasteboard.copy("secret", extra: [marker])
            f.store.captureNow(userInitiated: true)
        }
        XCTAssertEqual(f.pasteboard.reads, 0)
        XCTAssertTrue(f.store.model.items.isEmpty)
    }

    func testNonTextIsNotRead() throws {
        let f = try makeFixture()
        f.pasteboard.changeCount += 1
        f.pasteboard.types = [.png]
        f.store.captureNow(userInitiated: true)
        XCTAssertEqual(f.pasteboard.reads, 0)
    }

    func testChangeSeenWhileClipboardIsStillEmptyIsReadLater() throws {
        let f = try makeFixture()
        f.pasteboard.changeCount += 1
        f.store.captureNow(userInitiated: false)
        f.pasteboard.string = "a"
        f.pasteboard.types = [.string]
        f.store.captureNow(userInitiated: false)
        XCTAssertEqual(f.store.model.items.map(\.text), ["a"])
    }

    func testAskReadsOnlyWhenUserInitiated() throws {
        let f = try makeFixture()
        f.pasteboard.accessBehavior = .ask
        f.pasteboard.copy("a")
        f.store.captureNow(userInitiated: false)
        f.store.captureNow(userInitiated: false)
        XCTAssertEqual(f.pasteboard.reads, 0)
        f.store.captureNow(userInitiated: true)
        f.store.captureNow(userInitiated: true)
        XCTAssertEqual(f.pasteboard.reads, 1)
        XCTAssertEqual(f.store.model.items.map(\.text), ["a"])
    }

    func testAlwaysDenyNeverReads() throws {
        let f = try makeFixture()
        f.pasteboard.accessBehavior = .alwaysDeny
        f.pasteboard.copy("a")
        f.store.captureNow(userInitiated: true)
        XCTAssertEqual(f.pasteboard.reads, 0)
    }

    func testLimitSettingApplies() throws {
        let f = try makeFixture()
        for number in 1...12 {
            f.pasteboard.copy("\(number)")
            f.store.captureNow(userInitiated: false)
        }
        f.settings.historyLimit = 10
        XCTAssertEqual(f.store.model.items.count, 10)
        XCTAssertEqual(f.store.model.items.first?.text, "12")
    }

    func testStopFlushesAndReloads() throws {
        let f = try makeFixture()
        f.pasteboard.copy("a")
        f.store.captureNow(userInitiated: false)
        f.pasteboard.copy("b")
        f.store.captureNow(userInitiated: false)
        f.store.moveToTop(id: f.store.model.items[1].id)
        f.store.stop()

        XCTAssertEqual(f.persistence.load(), f.store.model.items)
        let attributes = try FileManager.default.attributesOfItem(atPath: f.file.path)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        let reopened = HistoryStore(settings: f.settings, persistence: f.persistence, pasteboard: f.pasteboard)
        XCTAssertEqual(reopened.model.items.map(\.text), ["a", "b"])
    }

    func testMissingAndCorruptFilesLoadEmpty() throws {
        let f = try makeFixture()
        XCTAssertEqual(f.persistence.load(), [])
        try f.persistence.save([ClipItem(text: "a", date: Date(timeIntervalSince1970: 1000))])
        try f.persistence.save([ClipItem(text: "b", date: Date(timeIntervalSince1970: 1000))])
        XCTAssertEqual(f.persistence.load().map(\.text), ["b"])
        try Data("not json".utf8).write(to: f.file)
        XCTAssertEqual(f.persistence.load(), [])
    }
}
