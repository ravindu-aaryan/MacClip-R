import XCTest
@testable import ClipVoiceCore

final class CommandParserTests: XCTestCase {
    private let parser = CommandParser()

    private func check(_ cases: [(String, VoiceCommand?)], file: StaticString = #filePath, line: UInt = #line) {
        for (text, expected) in cases {
            XCTAssertEqual(parser.parse(text), expected, "\"\(text)\"", file: file, line: line)
        }
    }

    private func check(_ phrases: [String], are command: VoiceCommand?,
                       file: StaticString = #filePath, line: UInt = #line) {
        check(phrases.map { ($0, command) }, file: file, line: line)
    }

    func testFixedPhrases() {
        check(["copy", "copy this", "copy that", "copy it", "copy selection"], are: .copySelection)
        check(["paste", "paste this", "paste that", "paste it"], are: .pasteLatest)
        check(["show list", "show the list", "show my list", "open list", "open the list", "open my list"],
              are: .showList)
        check(["hide list", "hide the list", "hide my list", "close list", "close the list", "close my list"],
              are: .hideList)
        check(["screenshot", "screen shot", "take screenshot", "take a screenshot",
               "take screen shot", "take a screen shot"], are: .screenshot)
        check(["change area", "change the area", "change screenshot area", "change the screenshot area"],
              are: .changeArea)
        check(["take it"], are: .takeIt)
        check(["cancel", "cancel it", "cancel that"], are: .cancel)
        check(["open screenshot", "open screenshots", "show screenshots", "show the screenshots",
               "show my screen shots", "open last screenshot", "open the screen shot",
               "show my last screenshots"], are: .openScreenshots)
    }

    func testNumbersAsDigitsAndWords() {
        let words = [
            "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten",
            "eleven", "twelve", "thirteen", "fourteen", "fifteen", "sixteen", "seventeen",
            "eighteen", "nineteen", "twenty", "twenty one", "twenty-two", "twenty three",
            "twenty four", "twenty five", "twenty six", "twenty seven", "twenty eight",
            "twenty nine", "thirty",
        ]
        for (index, word) in words.enumerated() {
            let n = index + 1
            check(["paste \(n)", "paste \(word)", "paste number \(n)"], are: .pasteItem(n))
            check(["copy \(n)", "copy \(word)", "copy item \(word)"], are: .copyItem(n))
        }
    }

    func testLargeNumbersAndOrdinals() {
        check([
            ("paste one hundred", .pasteItem(100)),
            ("paste one hundred five", .pasteItem(105)),
            ("paste one hundred and five", .pasteItem(105)),
            ("copy nine hundred ninety nine", .copyItem(999)),
            ("paste 999", .pasteItem(999)),
            ("paste seventh", .pasteItem(7)),
            ("paste 7th", .pasteItem(7)),
            ("copy 1st", .copyItem(1)),
            ("paste twenty first", .pasteItem(21)),
            ("paste item number 12", .pasteItem(12)),
        ])
    }

    func testHomophones() {
        let cases: [(String, Int)] = [
            ("won", 1), ("to", 2), ("too", 2), ("for", 4), ("fore", 4), ("ate", 8),
            ("tree", 3), ("free", 3), ("sex", 6), ("sicks", 6), ("tin", 10), ("ten", 10),
        ]
        for (word, n) in cases {
            check([("paste \(word)", .pasteItem(n)), ("copy \(word)", .copyItem(n))])
        }
    }

    func testMishearings() {
        for verb in ["coffee", "copie", "copied"] {
            check([("\(verb) 3", .copyItem(3))])
        }
        for verb in ["paced", "pased", "haste", "pasted", "pace"] {
            check([("\(verb) three", .pasteItem(3))])
        }
        check(["copied"], are: .copySelection)
        check(["pasted", "paced", "pased"], are: .pasteLatest)
        check(["change aria", "change the aria"], are: .changeArea)
        check(["coffee", "copie", "haste", "pace", "take that"], are: nil)
    }

    func testPunctuationAndPoliteness() {
        check([
            ("Paste 7.", .pasteItem(7)),
            ("Paste #7", .pasteItem(7)),
            ("  Copy,   that! ", .copySelection),
            ("Okay, take a screenshot now.", .screenshot),
            ("Hey please paste two please", .pasteItem(2)),
        ])
    }

    func testNegatives() {
        check([
            "", "   ", "please", "copy that file over there", "I will copy that later",
            "I took a screenshot", "paste zero", "paste 0", "paste 1000", "paste one thousand",
            "paste banana", "paste number", "paste one two", "paste one hundred and",
            "seven", "screenshots", "please take it away",
        ], are: nil)
    }

    func testUtteranceUsesAlternativesInOrder() {
        let heard = Utterance(text: "taste seven", alternatives: ["paste seven", "paste eleven"])
        XCTAssertEqual(parser.parse(heard), .pasteItem(7))
        XCTAssertEqual(parser.parse(Utterance(text: "copy", alternatives: ["paste"])), .copySelection)
        XCTAssertNil(parser.parse(Utterance(text: "hello", alternatives: ["yellow"])))
    }

    func testEveryContextualPhraseParses() {
        for phrase in CommandParser.contextualPhrases {
            XCTAssertNotNil(parser.parse(phrase), phrase)
        }
        XCTAssertTrue(CommandParser.contextualPhrases.contains("paste twenty"))
        XCTAssertTrue(CommandParser.contextualPhrases.contains("copy one"))
    }

    func testClipboardPhrases() {
        XCTAssertEqual(CommandParser().parse("Open clipboard."), .showList)
        XCTAssertEqual(CommandParser().parse("hide clipboard"), .hideList)
    }
}
