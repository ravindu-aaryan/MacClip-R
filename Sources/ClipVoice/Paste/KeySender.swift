import AppKit
import CoreGraphics

/// Synthesizes Command shortcuts. Requires the Accessibility permission.
@MainActor
enum PasteKeySender {
    // Virtual key codes are QWERTY key positions; other layouts are not supported.
    static let keyC: CGKeyCode = 8
    static let keyV: CGKeyCode = 9

    /// The hold-to-talk key may still be down; give the user a moment to release it.
    static func waitForModifierRelease() async {
        let modifiers: CGEventFlags = [.maskShift, .maskControl, .maskAlternate, .maskCommand]
        let clock = ContinuousClock()
        let deadline = clock.now + .milliseconds(500)
        while clock.now < deadline,
              !CGEventSource.flagsState(.combinedSessionState).intersection(modifiers).isEmpty {
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    /// Returns false, posting nothing, if macOS could not create the events.
    static func sendCommand(_ key: CGKeyCode) -> Bool {
        guard let down = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: true),
              let up = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: false) else { return false }
        down.flags = .maskCommand
        up.flags = .maskCommand
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
        return true
    }
}
