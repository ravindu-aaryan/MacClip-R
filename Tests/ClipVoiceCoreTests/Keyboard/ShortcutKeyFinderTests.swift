import XCTest
@testable import ClipVoiceCore

final class ShortcutKeyFinderTests: XCTestCase {
    /// Key codes of the letter and punctuation keys, row by row, left to right.
    private static let positions: [UInt16] = [
        12, 13, 14, 15, 17, 16, 32, 34, 31, 35,     // QWERTY: q w e r t y u i o p
        0, 1, 2, 3, 5, 4, 38, 40, 37, 41,           // a s d f g h j k l ;
        6, 7, 8, 9, 11, 45, 46, 43, 47, 44,         // z x c v b n m , . /
    ]

    private func layout(_ keys: String) -> (UInt16) -> String? {
        XCTAssertEqual(keys.count, Self.positions.count)
        let table = Dictionary(uniqueKeysWithValues: zip(Self.positions, keys.map { String($0) }))
        return { table[$0] }
    }

    private func check(_ keys: String, c: UInt16?, v: UInt16?,
                       file: StaticString = #filePath, line: UInt = #line) {
        let table = layout(keys)
        XCTAssertEqual(ShortcutKeyFinder.keyCode(for: "c", character: table), c, "c", file: file, line: line)
        XCTAssertEqual(ShortcutKeyFinder.keyCode(for: "v", character: table), v, "v", file: file, line: line)
    }

    func testQwerty() {
        check("qwertyuiopasdfghjkl;zxcvbnm,./", c: 8, v: 9)
    }

    func testAzerty() {
        let keys = "azertyuiopqsdfghjklmwxcvbn,;:!"
        check(keys, c: 8, v: 9)
        XCTAssertEqual(ShortcutKeyFinder.keyCode(for: "a", character: layout(keys)), 12)
    }

    func testDvorak() {
        check("',.pyfgcrlaoeuidhtns;qjkxbmwvz", c: 34, v: 47)
    }

    func testColemak() {
        let keys = "qwfpgjluy;arstdhneiozxcvbkm,./"
        check(keys, c: 8, v: 9)
        XCTAssertEqual(ShortcutKeyFinder.keyCode(for: "p", character: layout(keys)), 15)
    }

    func testCyrillicHasNoLatinLetters() {
        check("йцукенгшщзфывапролджячсмитьбю.", c: nil, v: nil)
    }

    func testLowestKeyCodeWinsAndCaseIsIgnored() {
        let code = ShortcutKeyFinder.keyCode(for: "c") { $0 == 20 || $0 == 40 ? "C" : nil }
        XCTAssertEqual(code, 20)
    }

    func testOnlyTypingKeysAreSearched() {
        var asked: [UInt16] = []
        let code = ShortcutKeyFinder.keyCode(for: "c") { key in
            asked.append(key)
            return nil
        }
        XCTAssertNil(code)
        XCTAssertEqual(asked, Array(0...50))
    }
}
