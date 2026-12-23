import XCTest
@testable import ClipVoiceCore

@MainActor
final class CoreTests: XCTestCase {
    func testAreaConversionRoundTripsOnSecondaryDisplay() {
        // A display left of and above the primary one.
        let screen = CGRect(x: -1920, y: 300, width: 1920, height: 1080)
        let local = CGRect(x: 100, y: 50, width: 400, height: 200)
        let global = AreaGeometry.appKitRect(fromLocal: local, screenFrame: screen)
        XCTAssertEqual(global, CGRect(x: -1820, y: 1130, width: 400, height: 200))
        XCTAssertEqual(AreaGeometry.localRect(fromAppKit: global, screenFrame: screen), local)
    }

    func testClamp() {
        let size = CGSize(width: 1000, height: 800)
        XCTAssertEqual(AreaGeometry.clamped(CGRect(x: 900, y: 700, width: 300, height: 300), toDisplaySize: size),
                       CGRect(x: 900, y: 700, width: 100, height: 100))
        XCTAssertNil(AreaGeometry.clamped(CGRect(x: 2000, y: 0, width: 50, height: 50), toDisplaySize: size))
        XCTAssertNil(AreaGeometry.clamped(CGRect(x: 0, y: 0, width: 5, height: 50), toDisplaySize: size))
    }

    func testSettingsDefaultsAndPersistence() throws {
        let suite = "ClipVoiceTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let first = AppSettings(defaults: defaults)
        XCTAssertEqual(first.listeningMode, .always)
        XCTAssertEqual(first.screenshotCount, 10)
        XCTAssertNil(first.screenshotArea)

        let area = ScreenArea(displayUUID: "D", rect: CGRect(x: 1, y: 2, width: 30, height: 40))
        first.screenshotArea = area
        first.imageFormat = .jpeg
        first.historyLimit = 50

        let second = AppSettings(defaults: defaults)
        XCTAssertEqual(second.screenshotArea, area)
        XCTAssertEqual(second.imageFormat, .jpeg)
        XCTAssertEqual(second.historyLimit, 50)

        second.screenshotArea = nil
        XCTAssertNil(AppSettings(defaults: defaults).screenshotArea)
    }

    func testNewSettingsDefaultsAndPersistence() throws {
        let suite = "ClipVoiceTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let first = AppSettings(defaults: defaults)
        XCTAssertFalse(first.wakeWordEnabled)
        XCTAssertFalse(first.soundCuesEnabled)
        XCTAssertFalse(first.hasSeenGuide)
        XCTAssertEqual(first.phrasePause, 0.8)
        XCTAssertEqual(first.historyExpiry, .never)
        XCTAssertEqual(first.ignoredApps, [])

        first.wakeWordEnabled = true
        first.phrasePause = 1.2
        first.historyExpiry = .week
        first.ignoredApps = [IgnoredApp(bundleID: "com.example.bank", name: "Bank")]
        let area = ScreenArea(displayUUID: "D", rect: CGRect(x: 1, y: 2, width: 30, height: 40))
        let other = ScreenArea(displayUUID: "E", rect: CGRect(x: 1, y: 2, width: 30, height: 40))
        first.saveNamedArea("area one", area: area)
        first.saveNamedArea("Area 1", area: other)

        let second = AppSettings(defaults: defaults)
        XCTAssertTrue(second.wakeWordEnabled)
        XCTAssertEqual(second.phrasePause, 1.2)
        XCTAssertEqual(second.historyExpiry, .week)
        XCTAssertEqual(second.ignoredApps, first.ignoredApps)
        XCTAssertEqual(second.namedAreas.count, 1)
        let saved = try XCTUnwrap(second.namedArea("AREA ONE"))
        XCTAssertEqual(saved.area, other)
        second.removeNamedArea(id: saved.id)
        XCTAssertEqual(AppSettings(defaults: defaults).namedAreas, [])
    }

    func testClipItemContentsRoundTrip() throws {
        let image = ClipImage(fileName: "a.png", width: 800, height: 600, digest: "00")
        let files = [URL(fileURLWithPath: "/tmp/a b.txt"), URL(fileURLWithPath: "/tmp/c.pdf")]
        for content in [ClipContent.text("t"), .image(image), .files(files)] {
            let item = ClipItem(content: content, date: Date(timeIntervalSince1970: 1000),
                                sourceApp: "Finder", sourceBundleID: "com.apple.finder")
            let data = try JSONEncoder().encode(item)
            XCTAssertEqual(try JSONDecoder().decode(ClipItem.self, from: data), item)
        }
        XCTAssertEqual(ClipItem(content: .image(image)).preview(), "Image 800 x 600")
        XCTAssertEqual(ClipItem(content: .files(files)).preview(), "a b.txt, c.pdf")
    }

    func testScreenshotIndexWithoutEditedFromLoads() throws {
        let old = #"[{"id":"6F9619FF-8B86-4D01-B42D-00CF4FC964FF","fileURL":"file:///tmp/a.png","date":1}]"#
        let items = try JSONDecoder().decode([ScreenshotItem].self, from: Data(old.utf8))
        XCTAssertEqual(items.count, 1)
        XCTAssertNil(items.first?.editedFrom)
    }

    func testPreviewIsOneLine() {
        XCTAssertEqual(ClipItem(text: "a\n  b\tc").preview(), "a b c")
        XCTAssertEqual(ClipItem(text: "abcdef").preview(maxLength: 3), "abc…")
    }
}
