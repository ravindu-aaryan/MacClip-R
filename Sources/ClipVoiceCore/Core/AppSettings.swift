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
    public static var screenshotIndexFile: URL { supportFolder.appendingPathComponent("screenshots.json") }
}
