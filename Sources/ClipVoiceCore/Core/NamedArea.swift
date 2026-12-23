import Foundation

/// A screenshot area saved under a spoken name.
public struct NamedArea: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let name: String
    public let area: ScreenArea

    public init(id: UUID = UUID(), name: String, area: ScreenArea) {
        self.id = id
        self.name = name
        self.area = area
    }
}

public enum AreaName {
    /// Form used to compare names: "Area One", "area 1" and "area won" are the same.
    public static func key(_ name: String) -> String {
        name.lowercased()
            .split(whereSeparator: { !($0.isLetter || $0.isNumber) })
            .map { word in NumberWords.value(of: [String(word)]).map { String($0) } ?? String(word) }
            .joined(separator: " ")
    }
}
