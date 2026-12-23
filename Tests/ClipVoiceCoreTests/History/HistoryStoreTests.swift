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
    var files: [URL] = []
    var image: Data?
    var fileReads = 0
    var imageReads = 0

    func readString() -> String? {
        reads += 1
        return string
    }

    func readFileURLs() -> [URL] {
        fileReads += 1
        return files
    }

    func readImage() -> Data? {
        imageReads += 1
        return image
    }

    func copy(image data: Data) {
        changeCount += 1
        image = data
        types = [.tiff, .png]
    }

    func copy(files urls: [URL]) {
        changeCount += 1
        files = urls
        string = urls.map(\.lastPathComponent).joined(separator: "\n")
        types = [.fileURL, .string]
    }

    func copy(_ text: String, extra: Set<NSPasteboard.PasteboardType> = []) {
        changeCount += 1
        string = text
        types = extra.union([.string])
    }
}

@MainActor
private final class FakeFrontmost {
    var bundleID: String?
}

@MainActor
final class HistoryStoreTests: XCTestCase {
    private struct Fixture {
        let store: HistoryStore
        let pasteboard: FakePasteboard
        let settings: AppSettings
        let persistence: HistoryPersistence
        let file: URL
        let folder: URL
        let images: HistoryImageStore
        let imageFolder: URL
        let frontmost: FakeFrontmost

        @MainActor
        func makeStore() -> HistoryStore {
            let frontmost = self.frontmost
            return HistoryStore(settings: settings, persistence: persistence, pasteboard: pasteboard,
                                images: images, frontmostApp: { ("App", frontmost.bundleID) })
        }

        func imageFiles() -> [String] {
            (try? FileManager.default.contentsOfDirectory(atPath: imageFolder.path)) ?? []
        }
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
        let imageFolder = folder.appendingPathComponent("images", isDirectory: true)
        let images = HistoryImageStore(folder: imageFolder)
        let frontmost = FakeFrontmost()
        let store = HistoryStore(settings: settings, persistence: persistence, pasteboard: pasteboard,
                                 images: images, frontmostApp: { ("App", frontmost.bundleID) })
        return Fixture(store: store, pasteboard: pasteboard, settings: settings,
                       persistence: persistence, file: file, folder: folder, images: images,
                       imageFolder: imageFolder, frontmost: frontmost)
    }

    private func picture(red: CGFloat, tiff: Bool = false) throws -> Data {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 4, height: 3, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: red, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 4, height: 3))
        let bitmap = NSBitmapImageRep(cgImage: try XCTUnwrap(context.makeImage()))
        if tiff { return try XCTUnwrap(bitmap.tiffRepresentation) }
        return try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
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
        f.pasteboard.types = [.pdf]
        f.store.captureNow(userInitiated: true)
        XCTAssertEqual(f.pasteboard.reads + f.pasteboard.fileReads + f.pasteboard.imageReads, 0)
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

        XCTAssertEqual(f.persistence.load().items, f.store.model.items)
        let attributes = try FileManager.default.attributesOfItem(atPath: f.file.path)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        let reopened = f.makeStore()
        XCTAssertEqual(reopened.model.items.map(\.text), ["a", "b"])
    }

    func testMissingAndCorruptFilesLoadEmpty() throws {
        let f = try makeFixture()
        XCTAssertEqual(f.persistence.load(), HistoryArchive())
        for text in ["a", "b"] {
            let item = ClipItem(text: text, date: Date(timeIntervalSince1970: 1000))
            try f.persistence.save(HistoryArchive(items: [item]))
        }
        XCTAssertEqual(f.persistence.load().items.map(\.text), ["b"])
        try Data("not json".utf8).write(to: f.file)
        XCTAssertEqual(f.persistence.load(), HistoryArchive())
        // Kept for rescue instead of being overwritten by the next save.
        XCTAssertEqual(try Data(contentsOf: f.persistence.unreadableURL), Data("not json".utf8))
    }

    func testVersion1FileIsMigrated() throws {
        let f = try makeFixture()
        let id = "6F9619FF-8B86-4D01-B42D-00CF4FC964FF"
        let old = """
        [{"id":"\(id)","text":"first","date":700000000,"sourceApp":"Notes"},
         {"id":"7F9619FF-8B86-4D01-B42D-00CF4FC964FF","text":"second","date":600000000}]
        """
        try FileManager.default.createDirectory(at: f.file.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try Data(old.utf8).write(to: f.file)

        let store = f.makeStore()
        XCTAssertEqual(store.model.items.map(\.text), ["first", "second"])
        XCTAssertEqual(store.model.items.first?.id.uuidString, id)
        XCTAssertEqual(store.model.items.first?.sourceApp, "Notes")
        XCTAssertEqual(store.model.items.first?.date, Date(timeIntervalSinceReferenceDate: 700_000_000))

        store.addText("third", sourceApp: nil)
        store.stop()
        let archive = f.persistence.load()
        XCTAssertEqual(archive.version, 2)
        XCTAssertEqual(archive.items.map(\.text), ["third", "first", "second"])
    }

    func testPinsSurviveOtherChanges() throws {
        let f = try makeFixture()
        let pin = PinnedClip(number: 2, item: ClipItem(text: "pinned", date: Date(timeIntervalSince1970: 1000)))
        try f.persistence.save(HistoryArchive(pins: [pin]))
        let store = f.makeStore()
        XCTAssertEqual(store.pin(number: 2), pin)
        XCTAssertNil(store.pin(number: 1))
        store.addText("new", sourceApp: nil)
        store.clear()
        store.addText("newer", sourceApp: nil)
        store.stop()
        XCTAssertEqual(f.persistence.load().pins, [pin])
    }

    func testTypeChoice() throws {
        let f = try makeFixture()
        f.pasteboard.copy(files: [URL(fileURLWithPath: "/tmp/a.txt")])
        f.store.captureNow(userInitiated: false)
        XCTAssertEqual(f.pasteboard.reads, 0)
        XCTAssertEqual(f.store.model.items.first?.content, .files([URL(fileURLWithPath: "/tmp/a.txt")]))

        f.pasteboard.copy("text wins", extra: [.png, .tiff])
        f.store.captureNow(userInitiated: false)
        XCTAssertEqual(f.pasteboard.imageReads, 0)
        XCTAssertEqual(f.store.model.items.first?.content, .text("text wins"))

        f.pasteboard.copy(image: try picture(red: 1, tiff: true))
        f.store.captureNow(userInitiated: false)
        f.store.finishImages()
        guard case .image(let image) = f.store.model.items.first?.content else { return XCTFail("no image") }
        XCTAssertEqual(image.width, 4)
        XCTAssertEqual(image.height, 3)
        XCTAssertEqual(try f.images.load(image.fileName).prefix(4), Data([0x89, 0x50, 0x4E, 0x47]))
        XCTAssertEqual(f.store.model.items.first?.sourceApp, "App")
    }

    func testCopyOrderIsKeptWhileAnImageIsWritten() throws {
        let f = try makeFixture()
        f.pasteboard.copy(image: try picture(red: 1))
        f.store.captureNow(userInitiated: false)
        f.pasteboard.copy("after")
        f.store.captureNow(userInitiated: false)
        f.store.finishImages()
        XCTAssertEqual(f.store.model.items.map(\.text), ["after", ""])
    }

    func testDuplicatesPerKindKeepTheID() throws {
        let f = try makeFixture()
        let files = [URL(fileURLWithPath: "/tmp/a"), URL(fileURLWithPath: "/tmp/b")]
        let png = try picture(red: 1)
        for _ in 1...2 {
            f.pasteboard.copy("t")
            f.store.captureNow(userInitiated: false)
            f.pasteboard.copy(files: files)
            f.store.captureNow(userInitiated: false)
            f.pasteboard.copy(image: png)
            f.store.captureNow(userInitiated: false)
            f.store.finishImages()
        }
        XCTAssertEqual(f.store.model.items.count, 3)
        let id = f.store.model.items[2].id
        f.pasteboard.copy("t")
        f.store.captureNow(userInitiated: false)
        XCTAssertEqual(f.store.model.items.first?.id, id)
        f.store.stop()
        XCTAssertEqual(f.imageFiles().count, 1)
    }

    func testPinNumbersAreStableAndReused() throws {
        let f = try makeFixture()
        for text in ["c", "b", "a"] { f.store.addText(text, sourceApp: nil) }
        let ids = f.store.model.items.map(\.id)
        XCTAssertEqual(f.store.pinItem(id: ids[0]), 1)
        XCTAssertEqual(f.store.pinItem(id: ids[1]), 2)
        XCTAssertEqual(f.store.pinItem(id: ids[2]), 3)
        XCTAssertEqual(f.store.pinItem(id: ids[1]), 2)
        XCTAssertNil(f.store.pinItem(id: UUID()))
        XCTAssertTrue(f.store.unpin(number: 2))
        XCTAssertFalse(f.store.unpin(number: 2))
        XCTAssertEqual(f.store.model.pins.map(\.number), [1, 3])
        XCTAssertEqual(f.store.pinItem(id: ids[1]), 2)
        XCTAssertEqual(f.store.model.pins.map(\.number), [1, 2, 3])
        XCTAssertEqual(f.store.model.items.map(\.id), ids)
        f.store.remove(id: ids[0])
        XCTAssertEqual(f.store.pin(number: 1)?.item.text, "a")
        XCTAssertNotEqual(f.store.pin(number: 1)?.id, ids[0])
        f.store.stop()
        XCTAssertEqual(f.makeStore().model.pins, f.store.model.pins)
    }

    func testPinsSurviveClearAndLimit() throws {
        let f = try makeFixture()
        f.store.addText("keep", sourceApp: nil)
        XCTAssertEqual(f.store.pinItem(id: f.store.model.items[0].id), 1)
        for number in 1...12 { f.store.addText("\(number)", sourceApp: nil) }
        f.settings.historyLimit = 10
        XCTAssertEqual(f.store.pin(number: 1)?.item.text, "keep")
        f.store.clear()
        XCTAssertTrue(f.store.model.items.isEmpty)
        XCTAssertEqual(f.store.model.pins.map(\.item.text), ["keep"])
    }

    func testIgnoredAppIsNeverRead() throws {
        let f = try makeFixture()
        f.settings.ignoredApps = [IgnoredApp(bundleID: "com.example.secret", name: "Secret")]
        f.frontmost.bundleID = "com.example.secret"
        f.pasteboard.copy("secret")
        f.store.captureNow(userInitiated: true)
        f.pasteboard.copy(files: [URL(fileURLWithPath: "/tmp/a")])
        f.store.captureNow(userInitiated: true)
        f.pasteboard.copy(image: try picture(red: 1))
        f.store.captureNow(userInitiated: true)
        // Marked as seen: switching apps does not read it afterwards.
        f.frontmost.bundleID = "com.example.other"
        f.store.captureNow(userInitiated: true)
        XCTAssertEqual(f.pasteboard.reads + f.pasteboard.fileReads + f.pasteboard.imageReads, 0)
        f.pasteboard.copy("fine")
        f.store.captureNow(userInitiated: false)
        XCTAssertEqual(f.store.model.items.first?.sourceBundleID, "com.example.other")
    }

    func testUnusedImageFilesAreRemoved() throws {
        let f = try makeFixture()
        for red in [0.2, 0.6, 1.0] {
            f.pasteboard.copy(image: try picture(red: red))
            f.store.captureNow(userInitiated: false)
        }
        f.store.finishImages()
        XCTAssertEqual(f.store.model.items.count, 3)
        f.store.pinItem(id: f.store.model.items[1].id)
        f.store.clear()
        f.store.stop()
        guard case .image(let pinned) = f.store.pin(number: 1)?.item.content else { return XCTFail("no pin") }
        XCTAssertEqual(f.imageFiles(), [pinned.fileName])
    }

    func testImageSizeLimits() throws {
        let f = try makeFixture()
        let png = try picture(red: 0.1)
        f.store.maximumImageBytes = png.count - 1
        f.pasteboard.copy(image: png)
        f.store.captureNow(userInitiated: false)
        f.store.finishImages()
        XCTAssertTrue(f.store.model.items.isEmpty)

        f.store.maximumImageBytes = 1_000_000
        f.store.totalImageBytes = png.count * 2 + png.count / 2
        for red in [0.2, 0.6, 1.0] {
            f.pasteboard.copy(image: try picture(red: red))
            f.store.captureNow(userInitiated: false)
            f.store.finishImages()
            if red == 0.2 { f.store.pinItem(id: f.store.model.items[0].id) }
        }
        // The oldest is pinned, so the next oldest goes.
        XCTAssertEqual(f.store.model.items.count, 2)
        XCTAssertEqual(f.store.model.items.last?.content, f.store.pin(number: 1)?.item.content)
    }

    func testPasteContent() async throws {
        let f = try makeFixture()
        let png = try picture(red: 1)
        f.pasteboard.copy(image: png)
        f.store.captureNow(userInitiated: false)
        f.store.finishImages()
        let item = try XCTUnwrap(f.store.model.items.first)
        let content = try await f.store.pasteContent(for: item)
        XCTAssertEqual(content, .image(png: png))

        f.images.removeAll(except: [])
        let gone = [item, ClipItem(content: .files([f.folder.appendingPathComponent("missing")]))]
        for entry in gone {
            do {
                _ = try await f.store.pasteContent(for: entry)
                XCTFail("expected itemUnavailable")
            } catch {
                XCTAssertEqual(error as? ClipVoiceError, .itemUnavailable)
            }
        }
        XCTAssertThrowsError(try f.images.load("../history.json"))
    }

    func testSearch() {
        let text = ClipItem(text: "Café invoice 42", sourceApp: "Mail")
        let image = ClipItem(content: .image(ClipImage(fileName: "a.png", width: 1, height: 1, digest: "d")))
        let files = ClipItem(content: .files([URL(fileURLWithPath: "/tmp/report.pdf")]))
        XCTAssertTrue(HistorySearch.matches(text, query: "cafe INVOICE"))
        XCTAssertTrue(HistorySearch.matches(text, query: "invoice mail"))
        XCTAssertFalse(HistorySearch.matches(text, query: "invoice receipt"))
        XCTAssertTrue(HistorySearch.matches(image, query: "image"))
        XCTAssertFalse(HistorySearch.matches(text, query: "image"))
        XCTAssertTrue(HistorySearch.matches(files, query: "files report"))
        XCTAssertTrue(HistorySearch.matches(files, query: "file"))
        XCTAssertFalse(HistorySearch.matches(image, query: "file"))
    }
}
