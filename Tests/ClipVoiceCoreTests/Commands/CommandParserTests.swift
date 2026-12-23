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
            XCTAssertTrue(parser.parse(phrase) != nil || parser.isWakeWordOnly(phrase), phrase)
        }
        XCTAssertTrue(CommandParser.contextualPhrases.contains("paste twenty"))
        XCTAssertTrue(CommandParser.contextualPhrases.contains("copy one"))
    }

    func testClipboardPhrases() {
        XCTAssertEqual(CommandParser().parse("Open clipboard."), .showList)
        XCTAssertEqual(CommandParser().parse("hide clipboard"), .hideList)
    }

    // MARK: Later commands

    private let always = CommandContext(mode: .always)
    private let wake = CommandContext(mode: .always, wakeWordRequired: true)

    private func check(_ cases: [(String, VoiceCommand?)], in context: CommandContext,
                       file: StaticString = #filePath, line: UInt = #line) {
        for (text, expected) in cases {
            XCTAssertEqual(parser.parse(text, context: context), expected, "\"\(text)\"", file: file, line: line)
        }
    }

    func testWakeWord() {
        check([
            ("Clip, paste 7.", .pasteItem(7)), ("hey clip please copy", .copySelection),
            ("click screenshot", .screenshot), ("clip search for invoice", .searchHistory("invoice")),
            ("clip screenshot chat", .screenshotOf("chat")),
            ("paste 7", nil), ("screenshot", nil), ("clip", nil), ("clip hello", nil), ("resume listening", nil),
            ("clip resume listening", .resumeListening),
        ], in: wake)
        // Allowed but not needed when the setting is off, or in hold mode.
        check([("clip paste 7", .pasteItem(7)), ("paste 7", .pasteItem(7)), ("click paste", nil)], in: always)
        check([("paste 7", .pasteItem(7))], in: CommandContext(mode: .holdToTalk, wakeWordRequired: true))
        // "Clip" ... pause ... "paste 7"
        XCTAssertTrue(parser.isWakeWordOnly("Clip."))
        XCTAssertFalse(parser.isWakeWordOnly("clip paste"))
        var heard = wake
        heard.wakeWordHeard = true
        check([("paste 7", .pasteItem(7)), ("hello", nil)], in: heard)
        check([("show clip board", .showList), ("hide clipboard", .hideList)], in: always)
    }

    func testPauseAndResume() {
        check(["pause listening", "stop listening", "pause listing"], are: .pauseListening)
        check(["resume listening", "start listening", "continue listening", "resume listing"], are: .resumeListening)
        check(["pause", "resume", "listening"], are: nil)
        for context in [CommandContext(isPaused: true), CommandContext(mode: .always, isPaused: true),
                        CommandContext(mode: .always, wakeWordRequired: true, isPaused: true)] {
            check([("resume listening", .resumeListening), ("clip resume listening", .resumeListening),
                   ("paste 7", nil), ("clip paste 7", nil), ("pause listening", nil), ("cancel", nil),
                   ("clip search for invoice", nil)], in: context)
        }
    }

    func testPins() {
        check([
            ("pin 3", .pinItem(3)), ("pin three", .pinItem(3)), ("pin item number 3", .pinItem(3)),
            ("pin number twenty one", .pinItem(21)), ("pin that", .pinItem(1)), ("pin", nil), ("pin zero", nil),
            ("unpin 2", .unpin(2)), ("unpin pin two", .unpin(2)), ("un pin 2", .unpin(2)),
            ("remove pin 2", .unpin(2)), ("delete pin number 2", .unpin(2)), ("unpin", nil),
            ("paste pin 2", .pastePin(2)), ("Paste pin to", .pastePin(2)), ("paste pinned item 2", .pastePin(2)),
            ("copy pin 2", .pastePin(2)), ("paste pen 2", .pastePin(2)), ("paste pin number two", .pastePin(2)),
            ("paste pin", nil), ("paste pin zero", nil), ("paste tin", .pasteItem(10)),
            ("show pins", .showList), ("show my pinned items", .showList),
        ])
        check([("pen 3", nil), ("pin 3", .pinItem(3)), ("clip pen 3", .pinItem(3))], in: always)
    }

    func testSearch() {
        check([
            ("search list for Invoice", .searchHistory("invoice")),
            ("search the clip board for tax return", .searchHistory("tax return")),
            ("search my history for 2024", .searchHistory("2024")),
            ("find invoice in the list", .searchHistory("invoice")),
            ("find in progress in my clipboard", .searchHistory("in progress")),
            ("look for invoice in list", .searchHistory("invoice")),
            ("clear search", .clearSearch), ("search", nil), ("search list", nil), ("find in the list", nil),
        ], in: always)
        check([
            ("search for the invoice", .searchHistory("the invoice")), ("search invoice", .searchHistory("invoice")),
            ("find invoice", .searchHistory("invoice")), ("look for invoice", .searchHistory("invoice")),
            ("search for", nil), ("find", nil), ("look", nil), ("look at this", nil),
        ])
        // Ordinary speech near an always-on microphone.
        check([("search for a restaurant", nil), ("find my keys", nil), ("look for it", nil)], in: always)
        check([("clip find invoice", .searchHistory("invoice"))], in: always)
    }

    func testScreenshotTextAndEditing() {
        check(["copy text from screenshot", "copy the text from the last screen shot", "copy screenshot text",
               "get text from screenshot", "Copy text from my last screenshot."], are: .copyScreenshotText)
        check(["edit screenshot", "edit the last screenshot", "mark up screenshot", "annotate this screen shot"],
              are: .editScreenshot)
        check(["copy text", "copy text from the letter", "edit", "edit this"], are: nil)
    }

    func testNamedAreas() {
        check([
            ("save area as Chat", .saveArea("chat")), ("save this area as main chat", .saveArea("main chat")),
            ("save the screen shot area as chat", .saveArea("chat")), ("save aria has chat", .saveArea("chat")),
            ("save area as area one", .saveArea("area one")),
            ("save area", nil), ("save area as", nil), ("save area as one two three four", nil), ("save it", nil),
            ("save the area for later", nil),
            ("delete area chat", .deleteArea("chat")), ("remove the chat area", .deleteArea("chat")),
            ("delete area", nil), ("delete chat", nil), ("delete screenshot area", nil),
            ("screenshot chat", .screenshotOf("chat")), ("screen shot main chat", .screenshotOf("main chat")),
            ("take a screenshot of the chat area", .screenshotOf("chat")),
            ("screenshot area one", .screenshotOf("area one")),
            ("screenshot area", nil), ("take chat", nil), ("a chat", nil),
        ])
        var context = always
        context.areaNames = ["Chat", "area 1"]
        check([
            ("screenshot chat", .screenshotOf("chat")), ("screenshot area one", .screenshotOf("area one")),
            ("screenshot looks good", nil), ("delete area chat", .deleteArea("chat")),
            ("remove the play area", nil), ("clip screenshot mail", .screenshotOf("mail")),
            ("screenshot", .screenshot),
        ], in: context)
    }

    func testKnownAreaNameWinsOverUnknownOne() {
        let heard = Utterance(text: "screenshot chap", alternatives: ["screenshot chat"])
        XCTAssertEqual(parser.parse(heard, context: CommandContext(areaNames: ["chat"])), .screenshotOf("chat"))
        XCTAssertEqual(parser.parse(heard), .screenshotOf("chap"))
        XCTAssertEqual(AreaName.key("Area One"), AreaName.key("area won"))
    }

    func testFinishedPhrases() {
        for phrase in ["hide list", "take it", "cancel", "pause listening", "screenshot", "clip hide list"] {
            XCTAssertTrue(parser.isFinished(phrase, context: always), phrase)
        }
        for phrase in ["paste", "copy", "copied", "paste seven", "paste twenty", "show", "hello",
                       "search list for invoice", "screenshot chat"] {
            XCTAssertFalse(parser.isFinished(phrase, context: always), phrase)
        }
        var context = always
        context.areaNames = ["chat"]
        XCTAssertFalse(parser.isFinished("screenshot", context: context))
        XCTAssertFalse(parser.isFinished("hide list", context: wake))
    }
}
