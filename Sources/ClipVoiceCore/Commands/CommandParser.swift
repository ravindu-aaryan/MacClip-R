import Foundation

/// Turns a spoken phrase into a command. The WHOLE phrase must match.
public struct CommandParser: Sendable {
    public init() {}

    public func parse(_ utterance: Utterance) -> VoiceCommand? {
        for candidate in [utterance.text] + utterance.alternatives {
            if let command = parse(candidate) { return command }
        }
        return nil
    }

    public func parse(_ text: String) -> VoiceCommand? {
        let words = Self.words(in: text)
        guard let verb = words.first else { return nil }
        let phrase = words.joined(separator: " ")
        if let command = Self.fixedCommands[phrase] ?? Self.misheardCommands[phrase] { return command }

        var rest = Array(words.dropFirst())
        if rest.count >= 2, rest[0] == "item", rest[1] == "number" {
            rest.removeFirst(2)
        } else if let first = rest.first, first == "number" || first == "item" {
            rest.removeFirst()
        }
        guard let number = NumberWords.value(of: rest) else { return nil }
        if Self.copyVerbs.contains(verb) { return .copyItem(number) }
        if Self.pasteVerbs.contains(verb) { return .pasteItem(number) }
        return nil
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
        return phrases
    }()

    // MARK: Phrases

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

    private static let fixedCommands: [String: VoiceCommand] =
        Dictionary(phraseTable, uniquingKeysWith: { first, _ in first })

    /// Accepted, but not offered to the recognizer.
    private static let misheardCommands: [String: VoiceCommand] = [
        "copied": .copySelection,
        "pasted": .pasteLatest, "paced": .pasteLatest, "pased": .pasteLatest,
        "change aria": .changeArea, "change the aria": .changeArea,
    ]

    // MARK: Normalizing

    /// Lowercase words without punctuation, with politeness removed from both ends.
    private static func words(in text: String) -> [String] {
        var words = text.lowercased()
            .split(whereSeparator: { !($0.isLetter || $0.isNumber) })
            .map { String($0) }
        let leading: Set<String> = ["please", "okay", "ok", "hey"]
        let trailing: Set<String> = ["please", "now"]
        while let first = words.first, leading.contains(first) { words.removeFirst() }
        while let last = words.last, trailing.contains(last) { words.removeLast() }
        return words
    }
}
