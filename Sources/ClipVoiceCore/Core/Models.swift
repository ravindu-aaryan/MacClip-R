import Foundation

/// One text entry in the clipboard history. Its number is not stored: number = array index + 1.
public struct ClipItem: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let text: String
    /// When it was last copied.
    public var date: Date
    /// Localized name of the app that was frontmost when it was copied, if known.
    public var sourceApp: String?

    public init(id: UUID = UUID(), text: String, date: Date = Date(), sourceApp: String? = nil) {
        self.id = id
        self.text = text
        self.date = date
        self.sourceApp = sourceApp
    }

    /// Single-line preview for lists.
    public func preview(maxLength: Int = 120) -> String {
        let flat = text.prefix(maxLength * 4)
            .split(whereSeparator: { $0.isWhitespace || $0.isNewline })
            .joined(separator: " ")
        return flat.count > maxLength ? String(flat.prefix(maxLength)) + "…" : flat
    }
}

/// One saved screenshot file.
public struct ScreenshotItem: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let fileURL: URL
    public let date: Date

    public init(id: UUID = UUID(), fileURL: URL, date: Date = Date()) {
        self.id = id
        self.fileURL = fileURL
        self.date = date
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
        }
    }
}
