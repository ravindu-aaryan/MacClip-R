import Foundation

/// What one history entry holds.
public enum ClipContent: Equatable, Sendable {
    case text(String)
    case image(ClipImage)
    /// Files copied in Finder. Only their locations are kept.
    case files([URL])
}

/// An image in the history. Its PNG data is a separate file, so the list stays small.
public struct ClipImage: Codable, Equatable, Sendable {
    /// Name inside `AppPaths.historyImagesFolder`, never a path.
    public let fileName: String
    public let width: Int
    public let height: Int
    /// Hex SHA-256 of the unencrypted PNG data; equal images have equal digests.
    public let digest: String

    public init(fileName: String, width: Int, height: Int, digest: String) {
        self.fileName = fileName
        self.width = width
        self.height = height
        self.digest = digest
    }
}

/// One entry in the clipboard history. Its number is not stored: number = array index + 1.
///
/// Saved as `{id, date, sourceApp?, sourceBundleID?}` plus ONE of `text`, `image` or `files`,
/// so entries written before images existed still load.
public struct ClipItem: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let content: ClipContent
    /// When it was last copied.
    public var date: Date
    /// Localized name of the app that was frontmost when it was copied, if known.
    public var sourceApp: String?
    public var sourceBundleID: String?

    public init(id: UUID = UUID(), content: ClipContent, date: Date = Date(),
                sourceApp: String? = nil, sourceBundleID: String? = nil) {
        self.id = id
        self.content = content
        self.date = date
        self.sourceApp = sourceApp
        self.sourceBundleID = sourceBundleID
    }

    public init(id: UUID = UUID(), text: String, date: Date = Date(), sourceApp: String? = nil) {
        self.init(id: id, content: .text(text), date: date, sourceApp: sourceApp)
    }

    /// The text to search: the text itself, the file paths one per line, or "" for an image.
    public var text: String {
        switch content {
        case .text(let text): return text
        case .files(let urls): return urls.map(\.path).joined(separator: "\n")
        case .image: return ""
        }
    }

    /// Single-line preview for lists.
    public func preview(maxLength: Int = 120) -> String {
        let source: String
        switch content {
        case .text(let text): source = text
        case .files(let urls): source = urls.map(\.lastPathComponent).joined(separator: ", ")
        case .image(let image): source = "Image \(image.width) x \(image.height)"
        }
        let flat = source.prefix(maxLength * 4)
            .split(whereSeparator: { $0.isWhitespace || $0.isNewline })
            .joined(separator: " ")
        return flat.count > maxLength ? String(flat.prefix(maxLength)) + "…" : flat
    }

    private enum CodingKeys: String, CodingKey {
        case id, text, image, files, date, sourceApp, sourceBundleID
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        date = try values.decode(Date.self, forKey: .date)
        sourceApp = try values.decodeIfPresent(String.self, forKey: .sourceApp)
        sourceBundleID = try values.decodeIfPresent(String.self, forKey: .sourceBundleID)
        if let image = try values.decodeIfPresent(ClipImage.self, forKey: .image) {
            content = .image(image)
        } else if let files = try values.decodeIfPresent([URL].self, forKey: .files) {
            content = .files(files)
        } else {
            content = .text(try values.decode(String.self, forKey: .text))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(id, forKey: .id)
        try values.encode(date, forKey: .date)
        try values.encodeIfPresent(sourceApp, forKey: .sourceApp)
        try values.encodeIfPresent(sourceBundleID, forKey: .sourceBundleID)
        switch content {
        case .text(let text): try values.encode(text, forKey: .text)
        case .image(let image): try values.encode(image, forKey: .image)
        case .files(let urls): try values.encode(urls, forKey: .files)
        }
    }
}

/// A copy of an entry that stays until it is unpinned. Pinning leaves the history entry in place.
public struct PinnedClip: Identifiable, Codable, Equatable, Sendable {
    /// Its own id, different from `item.id`, because both can be on screen together.
    public let id: UUID
    /// 1-based and stored: unpinning another pin never changes it.
    public let number: Int
    public let item: ClipItem

    public init(id: UUID = UUID(), number: Int, item: ClipItem) {
        self.id = id
        self.number = number
        self.item = item
    }
}

/// Everything saved in the history file.
public struct HistoryArchive: Codable, Equatable, Sendable {
    public var version: Int
    public var items: [ClipItem]
    public var pins: [PinnedClip]

    public init(items: [ClipItem] = [], pins: [PinnedClip] = []) {
        version = 2
        self.items = items
        self.pins = pins
    }
}

/// Data ready to be put on the pasteboard.
public enum PasteContent: Equatable, Sendable {
    case text(String)
    case image(png: Data)
    case files([URL])
}

/// An app whose copies are never stored.
public struct IgnoredApp: Codable, Equatable, Hashable, Identifiable, Sendable {
    public let bundleID: String
    public let name: String
    public var id: String { bundleID }

    public init(bundleID: String, name: String) {
        self.bundleID = bundleID
        self.name = name
    }
}

public enum HistoryExpiry: String, Codable, CaseIterable, Sendable {
    case never, day, week, month

    public var title: String {
        switch self {
        case .never: return "Never"
        case .day: return "After 1 day"
        case .week: return "After 7 days"
        case .month: return "After 30 days"
        }
    }

    /// Seconds an unpinned entry is kept; nil = forever.
    public var interval: TimeInterval? {
        switch self {
        case .never: return nil
        case .day: return 86_400
        case .week: return 7 * 86_400
        case .month: return 30 * 86_400
        }
    }
}

public enum SoundCue: CaseIterable, Sendable {
    case understood, failed, paused, resumed
}

/// One saved screenshot file.
public struct ScreenshotItem: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let fileURL: URL
    public let date: Date
    /// The screenshot this one is an edited copy of. Optional, so older index files still load.
    public let editedFrom: UUID?

    public init(id: UUID = UUID(), fileURL: URL, date: Date = Date(), editedFrom: UUID? = nil) {
        self.id = id
        self.fileURL = fileURL
        self.date = date
        self.editedFrom = editedFrom
    }
}

/// One finished spoken phrase from the recognizer.
public struct Utterance: Equatable, Sendable {
    /// Most likely transcription.
    public let text: String
    /// Other transcriptions, best first, not including `text`.
    public let alternatives: [String]

    public init(text: String, alternatives: [String] = []) {
        self.text = text
        self.alternatives = alternatives
    }
}

public enum VoiceCommand: Equatable, Sendable {
    case copySelection          // "copy"
    case copyItem(Int)          // "copy 7" (1-based)
    case pasteLatest            // "paste"
    case pasteItem(Int)         // "paste 7" (1-based)
    case showList               // "show list"
    case hideList               // "hide list"
    case screenshot             // "screenshot"
    case changeArea             // "change area"
    case takeIt                 // "take it"
    case cancel                 // "cancel"
    case openScreenshots        // "open screenshot(s)", "show screenshots"
    // U3
    case pauseListening         // "pause listening"
    case resumeListening        // "resume listening"; the only command that works while paused
    // U4
    case pinItem(Int)           // "pin 3": 1-based number in the list
    case unpin(Int)             // "unpin 2": pin number
    case pastePin(Int)          // "paste pin 2": pin number
    case searchHistory(String)  // "search list for invoice": lowercase words
    case clearSearch            // "clear search"
    // U7. Names are lowercase words; compare them with `AreaName.key`.
    case copyScreenshotText     // "copy text from screenshot"
    case saveArea(String)       // "save area as chat"
    case deleteArea(String)     // "delete area chat"
    case screenshotOf(String)   // "screenshot chat"
    // U8
    case editScreenshot         // "edit screenshot": the latest
}

public enum ListeningMode: String, Codable, CaseIterable, Sendable {
    case holdToTalk
    case always

    public var title: String {
        switch self {
        case .holdToTalk: return "Hold a key to talk"
        case .always: return "Always listening"
        }
    }
}

/// Modifier-only keys, so holding one never types into the frontmost app.
public enum HoldKey: String, Codable, CaseIterable, Sendable {
    case rightOption, rightCommand, rightControl, rightShift, fn

    public var title: String {
        switch self {
        case .rightOption: return "Right Option (⌥)"
        case .rightCommand: return "Right Command (⌘)"
        case .rightControl: return "Right Control (⌃)"
        case .rightShift: return "Right Shift (⇧)"
        case .fn: return "Fn / Globe"
        }
    }

    /// Virtual key code carried by the .flagsChanged event.
    public var keyCode: UInt16 {
        switch self {
        case .rightOption: return 61
        case .rightCommand: return 54
        case .rightControl: return 62
        case .rightShift: return 60
        case .fn: return 63
        }
    }

    /// Bit in NSEvent.modifierFlags.rawValue that is set while this exact (right-side) key is down.
    public var flagMask: UInt {
        switch self {
        case .rightOption: return 0x40        // NX_DEVICERALTKEYMASK
        case .rightCommand: return 0x10       // NX_DEVICERCMDKEYMASK
        case .rightControl: return 0x2000     // NX_DEVICERCTLKEYMASK
        case .rightShift: return 0x04         // NX_DEVICERSHIFTKEYMASK
        case .fn: return 0x80_0000            // NSEvent.ModifierFlags.function
        }
    }
}

public enum ImageFormat: String, Codable, CaseIterable, Sendable {
    case png, jpeg

    public var title: String { self == .png ? "PNG" : "JPEG" }
    public var fileExtension: String { self == .png ? "png" : "jpg" }
}

public enum ListeningStatus: Equatable, Sendable {
    /// Switched off by the user.
    case off
    /// Loading or downloading the speech model; text is shown to the user.
    case preparing(String)
    /// Hold-to-talk mode, waiting for the key. The microphone is not running.
    case ready
    /// The microphone is running.
    case listening
    /// Paused by the user; only "resume listening" is obeyed.
    case paused
    /// Cannot listen; text is shown to the user.
    case failed(String)
}

public enum PermissionKind: String, CaseIterable, Identifiable, Sendable {
    case microphone, speechRecognition, accessibility, screenRecording, clipboard
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .microphone: return "Microphone"
        case .speechRecognition: return "Speech Recognition"
        case .accessibility: return "Accessibility"
        case .screenRecording: return "Screen Recording"
        case .clipboard: return "Paste from Other Apps"
        }
    }

    public var reason: String {
        switch self {
        case .microphone: return "To hear your voice commands."
        case .speechRecognition: return "To turn speech into commands on this Mac."
        case .accessibility: return "To press Copy and Paste for you and to detect the hold-to-talk key."
        case .screenRecording: return "To take screenshots."
        case .clipboard: return "To save what you copy. Choose Allow so macOS does not ask every time."
        }
    }
}

public enum PermissionState: Equatable, Sendable {
    case granted
    case denied
    case notDetermined
}

public enum ClipVoiceError: LocalizedError, Equatable {
    case accessibilityDenied
    case screenRecordingDenied
    case nothingSelected
    case noTargetApp
    case historyEmpty
    case itemNotFound(Int)
    case displayUnavailable
    case captureFailed(String)
    case saveFailed(String)
    case pinNotFound(Int)
    case itemUnavailable
    case areaNotFound(String)
    case noAreaToSave
    case noScreenshot
    case noTextFound

    public var errorDescription: String? {
        switch self {
        case .accessibilityDenied: return "Allow ClipVoice in System Settings > Privacy & Security > Accessibility."
        case .screenRecordingDenied: return "Allow ClipVoice in System Settings > Privacy & Security > Screen Recording, then reopen it."
        case .nothingSelected: return "Nothing was copied. Select some text first."
        case .noTargetApp: return "No app to paste into."
        case .historyEmpty: return "The list is empty."
        case .itemNotFound(let n): return "There is no item \(n)."
        case .displayUnavailable: return "The screen with the saved area is not connected."
        case .captureFailed(let why): return "Screenshot failed: \(why)"
        case .saveFailed(let why): return "Could not save the screenshot: \(why)"
        case .pinNotFound(let n): return "There is no pin \(n)."
        case .itemUnavailable: return "This image or file is no longer available."
        case .areaNotFound(let name): return "There is no area named “\(name)”."
        case .noAreaToSave: return "Draw a screenshot area first. Say “change area”."
        case .noScreenshot: return "There are no screenshots yet."
        case .noTextFound: return "No text was found in the screenshot."
        }
    }
}
