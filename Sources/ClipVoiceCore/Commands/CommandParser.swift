import Foundation

/// What decides how a phrase is understood. The default accepts every command.
public struct CommandContext: Equatable, Sendable {
    public var mode: ListeningMode
    /// `settings.wakeWordEnabled`. Ignored in hold mode, where holding the key is enough.
    public var wakeWordRequired: Bool
    /// The previous phrase was only the wake word, so this one does not need it.
    public var wakeWordHeard: Bool
    /// Only `resumeListening` is returned while paused, with or without the wake word.
    public var isPaused: Bool
    /// Names of the saved areas, used to choose between alternative transcriptions.
    public var areaNames: [String]

    public init(mode: ListeningMode = .holdToTalk, wakeWordRequired: Bool = false, wakeWordHeard: Bool = false,
                isPaused: Bool = false, areaNames: [String] = []) {
        self.mode = mode
        self.wakeWordRequired = wakeWordRequired
        self.wakeWordHeard = wakeWordHeard
        self.isPaused = isPaused
        self.areaNames = areaNames
    }

    fileprivate var needsWakeWord: Bool { wakeWordRequired && mode == .always }
}

/// Turns a spoken phrase into a command. The WHOLE phrase must match.
public struct CommandParser: Sendable {
    public init() {}

    /// Tries `text`, then the alternatives in order. An unknown area name is returned only if nothing else matches.
    public func parse(_ utterance: Utterance, context: CommandContext = CommandContext()) -> VoiceCommand? {
        let candidates = [utterance.text] + utterance.alternatives
        for knownNamesOnly in [true, false] {
            for candidate in candidates {
                if let command = parse(candidate, context: context, knownNamesOnly: knownNamesOnly) { return command }
            }
        }
        return nil
    }

    public func parse(_ text: String, context: CommandContext = CommandContext()) -> VoiceCommand? {
        parse(text, context: context, knownNamesOnly: false)
    }

    /// The phrase is just "clip", with the command perhaps following after a pause.
    public func isWakeWordOnly(_ text: String) -> Bool {
        let words = Self.words(in: text)
        return words.count == 1 && Self.wakeWords.contains(words[0])
    }

    /// True if the phrase is a command that no further word could turn into another command.
    /// "hide list" is finished; "paste" and "paste twenty" are not.
    public func isFinished(_ text: String, context: CommandContext = CommandContext()) -> Bool {
        guard let command = parse(text, context: context) else { return false }
        var words = Self.words(in: text)
        Self.removeWakeWord(from: &words, lenient: context.needsWakeWord)
        let phrase = words.joined(separator: " ")
        guard Self.fixedCommands[phrase] != nil else { return false }
        if command == .copySelection || command == .pasteLatest { return false }     // a number may follow
        if command == .screenshot, !context.areaNames.isEmpty { return false }       // a name may follow
        return !Self.fixedCommands.contains { $0.key.hasPrefix(phrase + " ") && $0.value != command }
    }

    private func parse(_ text: String, context: CommandContext, knownNamesOnly: Bool) -> VoiceCommand? {
        var words = Self.words(in: text)
        let hasWakeWord = Self.removeWakeWord(from: &words, lenient: context.needsWakeWord) || context.wakeWordHeard
        let phrase = words.joined(separator: " ")
        let fixed = Self.fixedCommands[phrase] ?? Self.misheardCommands[phrase]
        if context.isPaused { return fixed == .resumeListening ? fixed : nil }
        if context.needsWakeWord, !hasWakeWord { return nil }
        if let fixed { return fixed }

        // In always mode, people nearby also talk. Loose phrases count only when clearly meant for ClipVoice.
        let isAddressed = context.mode == .holdToTalk || hasWakeWord
        if let command = Self.numberCommand(words, isAddressed: isAddressed)
            ?? Self.searchCommand(words, isAddressed: isAddressed) { return command }

        guard let command = Self.areaCommand(words) else { return nil }
        switch command {
        case .screenshotOf(let name), .deleteArea(let name):
            let key = AreaName.key(name)
            if context.areaNames.contains(where: { AreaName.key($0) == key }) { return command }
            return isAddressed && !knownNamesOnly ? command : nil
        default:
            return command
        }
    }

    // MARK: Commands with a number

    private static func numberCommand(_ words: [String], isAddressed: Bool) -> VoiceCommand? {
        guard let verb = words.first else { return nil }
        var rest = Array(words.dropFirst())

        // "unpin 2", "un pin 2", "remove pin 2"
        if verb == "unpin" || (["un", "remove", "delete"].contains(verb) && rest.first == "pin") {
            if rest.first == "pin" { rest.removeFirst() }
            return NumberWords.value(of: withoutItemWords(rest)).map { .unpin($0) }
        }
        if pasteVerbs.contains(verb) || copyVerbs.contains(verb) {
            if let first = rest.first, ["pin", "pinned", "pins", "pen"].contains(first) {
                rest.removeFirst()
                return NumberWords.value(of: withoutItemWords(rest)).map { .pastePin($0) }
            }
            guard let number = NumberWords.value(of: withoutItemWords(rest)) else { return nil }
            return copyVerbs.contains(verb) ? .copyItem(number) : .pasteItem(number)
        }
        if verb == "pin" || (verb == "pen" && isAddressed) {
            return NumberWords.value(of: withoutItemWords(rest)).map { .pinItem($0) }
        }
        return nil
    }

    /// Drops a leading "number", "item" or "item number".
    private static func withoutItemWords(_ words: [String]) -> [String] {
        if words.starts(with: ["item", "number"]) { return Array(words.dropFirst(2)) }
        if let first = words.first, first == "number" || first == "item" { return Array(words.dropFirst()) }
        return words
    }

    // MARK: Search

    private static func searchCommand(_ words: [String], isAddressed: Bool) -> VoiceCommand? {
        let words = joined(words, "clip", "board")
        guard let verb = words.first else { return nil }
        let places: Set<String> = ["list", "clipboard", "history"]
        var rest = words.dropFirst()

        if verb == "search" {
            // "search [the] list for invoice"
            var place = rest
            if let first = place.first, determiners.contains(first) { place.removeFirst() }
            if let first = place.first, places.contains(first) {
                place.removeFirst()
                if place.first == "for" { place.removeFirst() }
                return query(place)
            }
            guard isAddressed else { return nil }
            if rest.first == "for" { rest.removeFirst() }
            return query(rest)
        }

        if words.starts(with: ["look", "for"]) {
            rest.removeFirst()
        } else if verb != "find" {
            return nil
        }
        // "find invoice in [the] list"
        if let last = rest.last, places.contains(last) {
            var start = rest.dropLast()
            if let word = start.last, determiners.contains(word) { start.removeLast() }
            if let word = start.last, word == "in" || word == "on" { return query(start.dropLast()) }
        }
        return isAddressed ? query(rest) : nil
    }

    private static func query(_ words: ArraySlice<String>) -> VoiceCommand? {
        words.isEmpty ? nil : .searchHistory(words.joined(separator: " "))
    }

    // MARK: Named areas

    private static func areaCommand(_ words: [String]) -> VoiceCommand? {
        var rest = joined(words, "screen", "shot")[...]
        guard let verb = rest.first else { return nil }

        switch verb {
        case "save", "store":
            // "save [this] [screenshot] area as chat"
            rest.removeFirst()
            dropDeterminer(&rest)
            if rest.first == "screenshot" { rest.removeFirst() }
            guard let noun = rest.popFirst(), areaWords.contains(noun),
                  let link = rest.popFirst(), ["as", "has", "is"].contains(link) else { return nil }
            return areaName(rest).map { .saveArea($0) }

        case "delete", "remove", "forget":
            // "delete [the] area chat", "delete [the] chat area"
            rest.removeFirst()
            dropDeterminer(&rest)
            if let word = rest.first, word == "screenshot" || word == "saved" { rest.removeFirst() }
            if let first = rest.first, areaWords.contains(first) {
                rest.removeFirst()
            } else if let last = rest.last, areaWords.contains(last) {
                rest.removeLast()
            } else {
                return nil
            }
            return areaName(rest).map { .deleteArea($0) }

        default:
            // "[take a] screenshot [of] [the] chat [area]"
            if rest.first == "take" { rest.removeFirst() }
            if rest.first == "a" { rest.removeFirst() }
            guard rest.popFirst() == "screenshot" else { return nil }
            if rest.first == "of" { rest.removeFirst() }
            return areaName(rest).map { .screenshotOf($0) }
        }
    }

    /// One to three words, at most 40 characters, without "the" before or "area" after.
    private static func areaName(_ words: ArraySlice<String>) -> String? {
        var words = words
        dropDeterminer(&words)
        if words.count > 1, let last = words.last, areaWords.contains(last) { words.removeLast() }
        guard (1...3).contains(words.count) else { return nil }
        if words.count == 1, let only = words.first, areaWords.contains(only) { return nil }
        let name = words.joined(separator: " ")
        return name.count <= 40 ? name : nil
    }

    private static func dropDeterminer(_ words: inout ArraySlice<String>) {
        if let first = words.first, determiners.contains(first) { words.removeFirst() }
    }

    /// Joins every "first second" pair into one word.
    private static func joined(_ words: [String], _ first: String, _ second: String) -> [String] {
        var result: [String] = []
        for word in words {
            if word == second, result.last == first {
                result[result.count - 1] = first + second
            } else {
                result.append(word)
            }
        }
        return result
    }

    /// Phrases that bias the recognizer: every command phrase plus "paste/copy one" ... "twenty".
    public static let contextualPhrases: [String] = {
        let numbers = [
            "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten",
            "eleven", "twelve", "thirteen", "fourteen", "fifteen", "sixteen", "seventeen",
            "eighteen", "nineteen", "twenty",
        ]
        var phrases = CommandParser.phraseTable.map { $0.0 }
        for verb in ["paste", "copy"] {
            for number in numbers { phrases.append("\(verb) \(number)") }
        }
        for number in numbers.prefix(5) { phrases.append("paste pin \(number)") }
        return phrases + [
            "clip", "clip paste", "clip screenshot", "pin one", "unpin one",
            "pause listening", "resume listening", "clear search", "copy text from screenshot",
            "edit screenshot",
        ]
    }()

    // MARK: Phrases

    private static let wakeWords: Set<String> = ["clip", "klip"]
    /// Accepted as "clip" only while the wake word is required, where they cannot be ordinary speech.
    private static let misheardWakeWords: Set<String> = ["clips", "click", "clipped", "flip"]
    private static let determiners: Set<String> = ["the", "my", "this", "that", "current"]
    private static let areaWords: Set<String> = ["area", "aria"]
    private static let copyVerbs: Set<String> = ["copy", "coffee", "copie", "copied"]
    private static let pasteVerbs: Set<String> = ["paste", "paced", "pased", "haste", "pasted", "pace"]

    private static let phraseTable: [(String, VoiceCommand)] = {
        var table: [(String, VoiceCommand)] = [
            ("copy", .copySelection), ("copy this", .copySelection), ("copy that", .copySelection),
            ("copy it", .copySelection), ("copy selection", .copySelection),
            ("paste", .pasteLatest), ("paste this", .pasteLatest), ("paste that", .pasteLatest),
            ("paste it", .pasteLatest),
            ("screenshot", .screenshot), ("screen shot", .screenshot),
            ("take screenshot", .screenshot), ("take a screenshot", .screenshot),
            ("take screen shot", .screenshot), ("take a screen shot", .screenshot),
            ("change area", .changeArea), ("change the area", .changeArea),
            ("change screenshot area", .changeArea), ("change the screenshot area", .changeArea),
            ("change screen shot area", .changeArea), ("change the screen shot area", .changeArea),
            ("take it", .takeIt),
            ("cancel", .cancel), ("cancel it", .cancel), ("cancel that", .cancel),
        ]
        for determiner in ["", "the ", "my "] {
            for noun in ["list", "clipboard", "clip board"] {
                for verb in ["show", "open"] { table.append(("\(verb) \(determiner)\(noun)", .showList)) }
                for verb in ["hide", "close"] { table.append(("\(verb) \(determiner)\(noun)", .hideList)) }
            }
        }
        for verb in ["open", "show"] {
            for determiner in ["", "the ", "my ", "last ", "the last ", "my last "] {
                for noun in ["screenshot", "screenshots", "screen shot", "screen shots"] {
                    table.append(("\(verb) \(determiner)\(noun)", .openScreenshots))
                }
            }
        }
        return table
    }()

    /// Accepted; only a few of them are offered to the recognizer, in `contextualPhrases`.
    private static let laterPhraseTable: [(String, VoiceCommand)] = {
        var table: [(String, VoiceCommand)] = [
            ("pause listening", .pauseListening), ("stop listening", .pauseListening),
            ("resume listening", .resumeListening), ("start listening", .resumeListening),
            ("continue listening", .resumeListening),
            ("pin this", .pinItem(1)), ("pin that", .pinItem(1)), ("pin it", .pinItem(1)),
            ("pin latest", .pinItem(1)), ("pin the latest", .pinItem(1)),
            ("clear search", .clearSearch), ("clear the search", .clearSearch), ("stop searching", .clearSearch),
        ]
        for verb in ["show", "open"] {
            for determiner in ["", "the ", "my "] {
                for noun in ["pins", "pinned", "pinned items"] {
                    table.append(("\(verb) \(determiner)\(noun)", .showList))
                }
            }
        }
        for noun in ["screenshot", "screen shot"] {
            table.append(("copy \(noun) text", .copyScreenshotText))
            for determiner in ["", "the ", "my ", "this ", "last ", "latest ", "the last ", "the latest ", "my last "] {
                for verb in ["copy", "get"] {
                    for text in ["text", "the text"] {
                        table.append(("\(verb) \(text) from \(determiner)\(noun)", .copyScreenshotText))
                    }
                }
                for verb in ["edit", "mark up", "markup", "annotate"] {
                    table.append(("\(verb) \(determiner)\(noun)", .editScreenshot))
                }
            }
        }
        return table
    }()

    private static let fixedCommands: [String: VoiceCommand] =
        Dictionary(phraseTable + laterPhraseTable, uniquingKeysWith: { first, _ in first })

    /// Accepted, but not offered to the recognizer.
    private static let misheardCommands: [String: VoiceCommand] = [
        "copied": .copySelection,
        "pasted": .pasteLatest, "paced": .pasteLatest, "pased": .pasteLatest,
        "pause listing": .pauseListening, "paws listening": .pauseListening,
        "resume listing": .resumeListening, "presume listening": .resumeListening,
        "change aria": .changeArea, "change the aria": .changeArea,
    ]

    // MARK: Normalizing

    /// Lowercase words without punctuation, with politeness removed from both ends.
    private static func words(in text: String) -> [String] {
        var words = text.lowercased()
            .split(whereSeparator: { !($0.isLetter || $0.isNumber) })
            .map { String($0) }
        removePoliteness(from: &words)
        return words
    }

    private static func removePoliteness(from words: inout [String]) {
        let leading: Set<String> = ["please", "okay", "ok", "hey"]
        let trailing: Set<String> = ["please", "now"]
        while let first = words.first, leading.contains(first) { words.removeFirst() }
        while let last = words.last, trailing.contains(last) { words.removeLast() }
    }

    /// Removes "clip" from the front if a command follows it. Returns whether it was there.
    @discardableResult
    private static func removeWakeWord(from words: inout [String], lenient: Bool) -> Bool {
        guard words.count > 1, wakeWords.contains(words[0]) || (lenient && misheardWakeWords.contains(words[0]))
        else { return false }
        words.removeFirst()
        removePoliteness(from: &words)
        return true
    }
}
