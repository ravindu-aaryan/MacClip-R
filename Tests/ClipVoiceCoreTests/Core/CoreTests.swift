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

    func testPreviewIsOneLine() {
        XCTAssertEqual(ClipItem(text: "a\n  b\tc").preview(), "a b c")
        XCTAssertEqual(ClipItem(text: "abcdef").preview(maxLength: 3), "abc…")
    }
}
