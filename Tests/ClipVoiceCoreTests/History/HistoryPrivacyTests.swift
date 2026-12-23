import AppKit
import Security
import XCTest
@testable import ClipVoiceCore

/// A Keychain in memory.
private final class MemoryKeychain: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Data?
    private var readFailure: OSStatus?
    private var added = 0

    var key: Data? {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
    var failure: OSStatus? {
        get { lock.withLock { readFailure } }
        set { lock.withLock { readFailure = newValue } }
    }
    var adds: Int { lock.withLock { added } }

    var access: HistoryKeychain {
        HistoryKeychain(
            read: {
                if let failure = self.failure { return (failure, nil) }
                if let key = self.key { return (errSecSuccess, key) }
                return (errSecItemNotFound, nil)
            },
            add: { key in
                self.lock.withLock {
                    self.added += 1
                    self.stored = key
                }
                return errSecSuccess
            })
    }
}

@MainActor
private final class NoPasteboard: PasteboardReading {
    var changeCount = 0
    var types: Set<NSPasteboard.PasteboardType> = []
    var accessBehavior: NSPasteboard.AccessBehavior = .alwaysAllow
    func readString() -> String? { nil }
    func readFileURLs() -> [URL] { [] }
    func readImage() -> Data? { nil }
}

@MainActor
final class HistoryPrivacyTests: XCTestCase {
    private struct Fixture {
        let folder: URL
        let settings: AppSettings
        let keychain = MemoryKeychain()

        var file: URL { folder.appendingPathComponent("history.json") }
        var imageFolder: URL { folder.appendingPathComponent("images", isDirectory: true) }
        var unreadable: URL { folder.appendingPathComponent("history-unreadable.json") }

        /// A new sealer each time, like a new start of the app.
        @MainActor
        func makeStore() -> HistoryStore {
            let sealer = KeychainSealer(keychain: keychain.access)
            let store = HistoryStore(settings: settings,
                                     persistence: HistoryPersistence(fileURL: file, sealer: sealer),
                                     pasteboard: NoPasteboard(),
                                     images: HistoryImageStore(folder: imageFolder, sealer: sealer),
                                     frontmostApp: { ("App", nil) })
            store.finishLoading()
            return store
        }

        func write(_ data: Data, to url: URL) throws {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try data.write(to: url)
        }

        /// Every file and its bytes.
        func contents() throws -> [String: Data] {
            var result: [String: Data] = [:]
            for name in try FileManager.default.subpathsOfDirectory(atPath: folder.path) {
                if let data = try? Data(contentsOf: folder.appendingPathComponent(name)) { result[name] = data }
            }
            return result
        }
    }

    private func makeFixture() throws -> Fixture {
        let suite = "ClipVoicePrivacyTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        addTeardownBlock {
            UserDefaults.standard.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: folder)
        }
        return Fixture(folder: folder, settings: AppSettings(defaults: defaults))
    }

    private let png = Data([0x89, 0x50, 0x4E, 0x47]) + Data("picture bytes".utf8)

    /// A version 2 archive with one image, written without encryption.
    private func writePlainHistory(_ f: Fixture) throws -> (name: String, archive: HistoryArchive) {
        let name = try HistoryImageStore(folder: f.imageFolder).save(png: png)
        let image = ClipImage(fileName: name, width: 1, height: 1, digest: "d")
        let item = ClipItem(text: "secret words", date: Date())
        let archive = HistoryArchive(items: [item, ClipItem(content: .image(image))],
                                     pins: [PinnedClip(number: 3, item: item)])
        try HistoryPersistence(fileURL: f.file).save(archive)
        return (name, archive)
    }

    private func assertSealed(_ url: URL, without text: String, line: UInt = #line) throws {
        let data = try Data(contentsOf: url)
        XCTAssertEqual(data.prefix(4), Data("CVH1".utf8), line: line)
        XCTAssertNil(data.range(of: Data(text.utf8)), line: line)
    }

    func testPlainVersion2FilesMigrate() throws {
        let f = try makeFixture()
        let (name, archive) = try writePlainHistory(f)
        try f.write(Data("secret words, broken".utf8), to: f.unreadable)

        let store = f.makeStore()
        XCTAssertNil(store.lockedMessage)
        XCTAssertEqual(store.model.items.map(\.id), archive.items.map(\.id))
        XCTAssertEqual(store.model.pins.map(\.number), [3])
        store.stop()

        XCTAssertEqual(f.keychain.adds, 1)
        XCTAssertEqual(f.keychain.key?.count, 32)
        try assertSealed(f.file, without: "secret words")
        try assertSealed(f.imageFolder.appendingPathComponent(name), without: "picture bytes")
        XCTAssertFalse(FileManager.default.fileExists(atPath: f.unreadable.path))

        let reopened = f.makeStore()
        XCTAssertNil(reopened.lockedMessage)
        XCTAssertEqual(reopened.model.items.map(\.id), archive.items.map(\.id))
        XCTAssertEqual(try HistoryImageStore.current.load(name), png)
        XCTAssertEqual(f.keychain.adds, 1)
    }

    func testPlainVersion1FileMigrates() throws {
        let f = try makeFixture()
        let old = #"[{"id":"6F9619FF-8B86-4D01-B42D-00CF4FC964FF","text":"secret words","date":700000000}]"#
        try f.write(Data(old.utf8), to: f.file)
        let store = f.makeStore()
        XCTAssertEqual(store.model.items.map(\.text), ["secret words"])
        store.stop()
        try assertSealed(f.file, without: "secret words")
        XCTAssertEqual(f.makeStore().model.items.map(\.text), ["secret words"])
    }

    /// Changes everything it can, then checks that no file changed.
    private func assertUntouched(_ f: Fixture, line: UInt = #line) throws -> HistoryStore {
        let before = try f.contents()
        let store = f.makeStore()
        XCTAssertNotNil(store.lockedMessage, line: line)
        store.addText("new", sourceApp: nil)
        XCTAssertEqual(store.model.items.first?.text, "new", line: line)
        store.pinItem(id: store.model.items[0].id)
        store.clear()
        store.stop()
        XCTAssertEqual(try f.contents(), before, line: line)
        return store
    }

    private func makeSealedFixture() throws -> Fixture {
        let f = try makeFixture()
        _ = try writePlainHistory(f)
        f.makeStore().stop()
        return f
    }

    func testDeniedKeychainChangesNothing() throws {
        let f = try makeSealedFixture()
        for status in [errSecAuthFailed, errSecUserCanceled, errSecInteractionNotAllowed] {
            f.keychain.failure = status
            _ = try assertUntouched(f)
        }
        XCTAssertEqual(f.keychain.adds, 1)
        f.keychain.failure = nil
        XCTAssertEqual(f.makeStore().model.items.count, 2)
    }

    func testDeniedKeychainLeavesPlainHistoryAsItWas() throws {
        let f = try makeFixture()
        _ = try writePlainHistory(f)
        f.keychain.failure = errSecAuthFailed
        _ = try assertUntouched(f)
        XCTAssertEqual(f.keychain.adds, 0)
    }

    func testWrongKeyChangesNothing() throws {
        let f = try makeSealedFixture()
        f.keychain.key = Data(repeating: 7, count: 32)
        _ = try assertUntouched(f)
    }

    func testMissingKeyIsNotReplaced() throws {
        let f = try makeSealedFixture()
        f.keychain.key = nil
        _ = try assertUntouched(f)
        XCTAssertNil(f.keychain.key)
        XCTAssertEqual(f.keychain.adds, 1)
    }

    func testExpiryKeepsPins() throws {
        let f = try makeFixture()
        let now = Date()
        let ages: [(String, TimeInterval)] = [("hour", 3_600), ("days", 2 * 86_400),
                                              ("weeks", 8 * 86_400), ("months", 31 * 86_400)]
        let items = ages.map { ClipItem(text: $0.0, date: now.addingTimeInterval(-$0.1)) }
        try HistoryPersistence(fileURL: f.file).save(
            HistoryArchive(items: items, pins: [PinnedClip(number: 1, item: items[3])]))
        let store = f.makeStore()
        XCTAssertEqual(store.model.items.count, 4)

        let steps: [(HistoryExpiry, [String])] = [
            (.month, ["hour", "days", "weeks"]), (.week, ["hour", "days"]), (.day, ["hour"]),
        ]
        for (expiry, kept) in steps {
            f.settings.historyExpiry = expiry
            XCTAssertEqual(store.model.items.map(\.text), kept)
        }
        store.removeExpired(now: now.addingTimeInterval(2 * 86_400))
        XCTAssertTrue(store.model.items.isEmpty)
        XCTAssertEqual(store.model.pins.map(\.item.text), ["months"])
        store.stop()
    }
}
