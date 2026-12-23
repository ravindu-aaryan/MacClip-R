import Foundation

/// Searching the history, by voice and in the main window.
public enum HistorySearch {
    /// Every word of the query must occur in the entry's text or source app, ignoring case and accents.
    /// "image" and "file(s)" also match entries of that kind.
    public static func matches(_ item: ClipItem, query: String) -> Bool {
        let text = item.text
        return query.split(whereSeparator: { $0.isWhitespace }).allSatisfy { word in
            isKind(String(word).lowercased(), of: item.content)
                || contains(text, word)
                || contains(item.sourceApp ?? "", word)
        }
    }

    private static func contains(_ text: String, _ word: Substring) -> Bool {
        text.range(of: word, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }

    private static func isKind(_ word: String, of content: ClipContent) -> Bool {
        switch content {
        case .image: return word == "image" || word == "images"
        case .files: return word == "file" || word == "files"
        case .text: return false
        }
    }
}
