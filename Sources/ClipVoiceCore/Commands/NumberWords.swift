import Foundation

/// Turns the words after "copy"/"paste" into an item number.
enum NumberWords {
    static let range: ClosedRange<Int> = 1...999

    private static let units: [String: Int] = [
        "one": 1, "two": 2, "three": 3, "four": 4, "five": 5,
        "six": 6, "seven": 7, "eight": 8, "nine": 9,
    ]

    private static let teens: [String: Int] = [
        "ten": 10, "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14,
        "fifteen": 15, "sixteen": 16, "seventeen": 17, "eighteen": 18, "nineteen": 19,
    ]

    private static let tens: [String: Int] = [
        "twenty": 20, "thirty": 30, "forty": 40, "fifty": 50,
        "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90,
    ]

    /// Safe only because these words are looked up where a number is expected.
    private static let homophones: [String: String] = [
        "won": "one", "to": "two", "too": "two", "for": "four", "fore": "four", "ate": "eight",
        "tree": "three", "free": "three", "sex": "six", "sicks": "six", "tin": "ten",
    ]

    /// Ordinal -> cardinal. Only the last word of a number may be an ordinal.
    private static let ordinals: [String: String] = [
        "first": "one", "second": "two", "third": "three", "fourth": "four", "fifth": "five",
        "sixth": "six", "seventh": "seven", "eighth": "eight", "ninth": "nine", "tenth": "ten",
        "eleventh": "eleven", "twelfth": "twelve", "thirteenth": "thirteen", "fourteenth": "fourteen",
        "fifteenth": "fifteen", "sixteenth": "sixteen", "seventeenth": "seventeen",
        "eighteenth": "eighteen", "nineteenth": "nineteen", "twentieth": "twenty",
        "thirtieth": "thirty", "fortieth": "forty", "fiftieth": "fifty", "sixtieth": "sixty",
        "seventieth": "seventy", "eightieth": "eighty", "ninetieth": "ninety", "hundredth": "hundred",
    ]

    /// `words` must be lowercase and without punctuation. All of them must form one number.
    static func value(of words: [String]) -> Int? {
        if words.count == 1, let number = digits(words[0]) {
            return range.contains(number) ? number : nil
        }
        var normalized = words.map { homophones[$0] ?? $0 }
        if let last = normalized.last, let cardinal = ordinals[last] {
            normalized[normalized.count - 1] = cardinal
        }
        return cardinal(normalized)
    }

    /// "7" or "7th".
    private static func digits(_ word: String) -> Int? {
        var body = word
        if ["st", "nd", "rd", "th"].contains(where: { word.hasSuffix($0) }) {
            body = String(word.dropLast(2))
        }
        guard !body.isEmpty, body.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return Int(body)
    }

    private static func cardinal(_ words: [String]) -> Int? {
        var rest = words
        var total = 0
        if rest.count >= 2, rest[1] == "hundred", let hundreds = units[rest[0]] {
            total = hundreds * 100
            rest.removeFirst(2)
            if rest.isEmpty { return total }
            if rest[0] == "and" { rest.removeFirst() }
        }
        if rest.count == 1, let small = units[rest[0]] ?? teens[rest[0]] ?? tens[rest[0]] {
            return total + small
        }
        if rest.count == 2, let ten = tens[rest[0]], let unit = units[rest[1]] {
            return total + ten + unit
        }
        return nil
    }
}
