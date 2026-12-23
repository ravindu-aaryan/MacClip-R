import Combine
import Foundation

/// All user settings, saved to UserDefaults on every change.
///
/// Combine note: `$property` publishers fire BEFORE the property changes. In a sink, use the
/// value passed to the closure, never `settings.property`.
@MainActor
public final class AppSettings: ObservableObject {
    public static let screenshotCountRange: ClosedRange<Int> = 1...50
    public static let historyLimitRange: ClosedRange<Int> = 10...1000
    public static let phrasePauseRange: ClosedRange<Double> = 0.4...2.0

    @Published public var listeningEnabled: Bool { didSet { defaults.set(listeningEnabled, forKey: Key.listeningEnabled) } }
    @Published public var listeningMode: ListeningMode { didSet { defaults.set(listeningMode.rawValue, forKey: Key.listeningMode) } }
    @Published public var holdKey: HoldKey { didSet { defaults.set(holdKey.rawValue, forKey: Key.holdKey) } }
    /// Number of screenshots shown in the strip.
    @Published public var screenshotCount: Int { didSet { defaults.set(screenshotCount, forKey: Key.screenshotCount) } }
    @Published public var saveFolder: URL { didSet { defaults.set(saveFolder.path, forKey: Key.saveFolder) } }
    @Published public var imageFormat: ImageFormat { didSet { defaults.set(imageFormat.rawValue, forKey: Key.imageFormat) } }
    /// Maximum number of text entries kept.
    @Published public var historyLimit: Int { didSet { defaults.set(historyLimit, forKey: Key.historyLimit) } }
    /// Background of the clipboard box: 0 = clear glass, 1 = solid.
    @Published public var clipboardOpacity: Double { didSet { defaults.set(clipboardOpacity, forKey: Key.clipboardOpacity) } }
    /// Last saved screenshot area; nil until the user draws one, or after a reset.
    @Published public var screenshotArea: ScreenArea? {
        didSet {
            if let area = screenshotArea, let data = try? JSONEncoder().encode(area) {
                defaults.set(data, forKey: Key.screenshotArea)
            } else {
                defaults.removeObject(forKey: Key.screenshotArea)
            }
        }
    }

    // U3 Voice
    /// Always mode only: commands must start with "clip". Hold mode never needs it.
    @Published public var wakeWordEnabled: Bool { didSet { defaults.set(wakeWordEnabled, forKey: Key.wakeWordEnabled) } }
    @Published public var soundCuesEnabled: Bool { didSet { defaults.set(soundCuesEnabled, forKey: Key.soundCuesEnabled) } }
    /// Always mode: seconds of silence that end a phrase.
    @Published public var phrasePause: Double { didSet { defaults.set(phrasePause, forKey: Key.phrasePause) } }

    // U4, U5 History
    @Published public var ignoredApps: [IgnoredApp] { didSet { store(ignoredApps, forKey: Key.ignoredApps) } }
    @Published public var historyExpiry: HistoryExpiry { didSet { defaults.set(historyExpiry.rawValue, forKey: Key.historyExpiry) } }

    // U7 Named areas. Names are unique by `AreaName.key`; change them with the functions below.
    @Published public private(set) var namedAreas: [NamedArea] { didSet { store(namedAreas, forKey: Key.namedAreas) } }

    // U9
    @Published public var hasSeenGuide: Bool { didSet { defaults.set(hasSeenGuide, forKey: Key.hasSeenGuide) } }

    private let defaults: UserDefaults

    private enum Key {
        static let listeningEnabled = "listeningEnabled"
        static let listeningMode = "listeningMode"
        static let holdKey = "holdKey"
        static let screenshotCount = "screenshotCount"
        static let saveFolder = "saveFolder"
        static let imageFormat = "imageFormat"
        static let historyLimit = "historyLimit"
        static let screenshotArea = "screenshotArea"
        static let clipboardOpacity = "clipboardOpacity"
        static let wakeWordEnabled = "wakeWordEnabled"
        static let soundCuesEnabled = "soundCuesEnabled"
        static let phrasePause = "phrasePause"
        static let ignoredApps = "ignoredApps"
        static let historyExpiry = "historyExpiry"
        static let namedAreas = "namedAreas"
        static let hasSeenGuide = "hasSeenGuide"
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        listeningEnabled = defaults.object(forKey: Key.listeningEnabled) as? Bool ?? true
        listeningMode = defaults.string(forKey: Key.listeningMode).flatMap(ListeningMode.init(rawValue:)) ?? .always
        holdKey = defaults.string(forKey: Key.holdKey).flatMap(HoldKey.init(rawValue:)) ?? .rightOption
        screenshotCount = Self.clamp(defaults.object(forKey: Key.screenshotCount) as? Int ?? 10, Self.screenshotCountRange)
        saveFolder = defaults.string(forKey: Key.saveFolder).map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? AppPaths.defaultScreenshotFolder
        imageFormat = defaults.string(forKey: Key.imageFormat).flatMap(ImageFormat.init(rawValue:)) ?? .png
        historyLimit = Self.clamp(defaults.object(forKey: Key.historyLimit) as? Int ?? 100, Self.historyLimitRange)
        clipboardOpacity = min(max(defaults.object(forKey: Key.clipboardOpacity) as? Double ?? 0.4, 0), 1)
        screenshotArea = defaults.data(forKey: Key.screenshotArea)
            .flatMap { try? JSONDecoder().decode(ScreenArea.self, from: $0) }
        wakeWordEnabled = defaults.object(forKey: Key.wakeWordEnabled) as? Bool ?? false
        soundCuesEnabled = defaults.object(forKey: Key.soundCuesEnabled) as? Bool ?? false
        let pause = defaults.object(forKey: Key.phrasePause) as? Double ?? 0.8
        phrasePause = min(max(pause, Self.phrasePauseRange.lowerBound), Self.phrasePauseRange.upperBound)
        ignoredApps = defaults.data(forKey: Key.ignoredApps)
            .flatMap { try? JSONDecoder().decode([IgnoredApp].self, from: $0) } ?? []
        historyExpiry = defaults.string(forKey: Key.historyExpiry).flatMap(HistoryExpiry.init(rawValue:)) ?? .never
        namedAreas = defaults.data(forKey: Key.namedAreas)
            .flatMap { try? JSONDecoder().decode([NamedArea].self, from: $0) } ?? []
        hasSeenGuide = defaults.object(forKey: Key.hasSeenGuide) as? Bool ?? false
    }

    // MARK: Named areas

    public func namedArea(_ name: String) -> NamedArea? {
        let key = AreaName.key(name)
        return namedAreas.first { AreaName.key($0.name) == key }
    }

    /// Adds the area, or replaces the one with the same name.
    public func saveNamedArea(_ name: String, area: ScreenArea) {
        let key = AreaName.key(name)
        if let index = namedAreas.firstIndex(where: { AreaName.key($0.name) == key }) {
            namedAreas[index] = NamedArea(id: namedAreas[index].id, name: name, area: area)
        } else {
            namedAreas.append(NamedArea(name: name, area: area))
        }
    }

    public func removeNamedArea(id: UUID) {
        namedAreas.removeAll { $0.id == id }
    }

    private func store<Value: Encodable>(_ value: Value, forKey key: String) {
        if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: key) }
    }

    private static func clamp(_ value: Int, _ range: ClosedRange<Int>) -> Int {
        min(max(value, range.lowerBound), range.upperBound)
    }
}

public enum AppPaths {
    /// ~/Pictures/ClipVoice
    public static var defaultScreenshotFolder: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Pictures", isDirectory: true)
            .appendingPathComponent("ClipVoice", isDirectory: true)
    }

    /// ~/Library/Application Support/ClipVoice. Writers create it if missing.
    public static var supportFolder: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/ClipVoice", isDirectory: true)
    }

    public static var historyFile: URL { supportFolder.appendingPathComponent("history.json") }
    /// PNG files of images in the history (U4).
    public static var historyImagesFolder: URL {
        supportFolder.appendingPathComponent("HistoryImages", isDirectory: true)
    }
    public static var screenshotIndexFile: URL { supportFolder.appendingPathComponent("screenshots.json") }
}
