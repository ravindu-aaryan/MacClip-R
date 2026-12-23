import AppKit
import ApplicationServices
import AVFoundation
import Speech

/// Checks, requests and opens System Settings for each permission. Holds no state.
@MainActor
public final class PermissionCenter {
    public init() {}

    public func state(of kind: PermissionKind) -> PermissionState {
        switch kind {
        case .microphone:
            switch AVCaptureDevice.authorizationStatus(for: .audio) {
            case .authorized: return .granted
            case .notDetermined: return .notDetermined
            default: return .denied
            }
        case .speechRecognition:
            switch SFSpeechRecognizer.authorizationStatus() {
            case .authorized: return .granted
            case .notDetermined: return .notDetermined
            default: return .denied
            }
        case .accessibility:
            // macOS does not tell "denied" from "never asked" here.
            return AXIsProcessTrusted() ? .granted : .notDetermined
        case .screenRecording:
            return CGPreflightScreenCaptureAccess() ? .granted : .notDetermined
        case .clipboard:
            switch NSPasteboard.general.accessBehavior {
            // .default = macOS has never shown its alert, so reading still works. After the first
            // alert it becomes .ask, and only then does the user have something to change.
            case .alwaysAllow, .default: return .granted
            case .alwaysDeny: return .denied
            default: return .notDetermined
            }
        }
    }

    public func allStates() -> [PermissionKind: PermissionState] {
        Dictionary(uniqueKeysWithValues: PermissionKind.allCases.map { ($0, state(of: $0)) })
    }

    /// Shows the system prompt if macOS still offers one, otherwise opens the settings pane.
    public func request(_ kind: PermissionKind) async {
        switch kind {
        case .microphone:
            if state(of: kind) == .notDetermined {
                _ = await AVCaptureDevice.requestAccess(for: .audio)
            } else {
                openSettings(for: kind)
            }
        case .speechRecognition:
            if state(of: kind) == .notDetermined {
                await Self.requestSpeech()
            } else {
                openSettings(for: kind)
            }
        case .accessibility:
            // The value of kAXTrustedCheckOptionPrompt. This prompt has its own Open Settings button.
            let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(options)
        case .screenRecording:
            // Prompts only the first time, so also open the pane.
            if !CGRequestScreenCaptureAccess() { openSettings(for: kind) }
        case .clipboard:
            // The app is listed in System Settings only after its first pasteboard alert.
            if NSPasteboard.general.accessBehavior == .default {
                _ = NSPasteboard.general.string(forType: .string)
            }
            openSettings(for: kind)
        }
    }

    public func openSettings(for kind: PermissionKind) {
        let pane: String
        switch kind {
        case .microphone: pane = "Privacy_Microphone"
        case .speechRecognition: pane = "Privacy_SpeechRecognition"
        case .accessibility: pane = "Privacy_Accessibility"
        case .screenRecording: pane = "Privacy_ScreenCapture"
        case .clipboard: pane = "Privacy_Pasteboard"
        }
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }

    // nonisolated: the framework calls back on a background thread.
    private nonisolated static func requestSpeech() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            SFSpeechRecognizer.requestAuthorization { _ in continuation.resume() }
        }
    }
}
