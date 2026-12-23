import AppKit
import Carbon
import ClipVoiceCore
import CoreGraphics

/// Synthesizes Command shortcuts. Requires the Accessibility permission.
@MainActor
enum PasteKeySender {
    /// The keys that mean Cmd+C and Cmd+V in the keyboard layout in use now.
    static var keyC: CGKeyCode { keyCode(for: "c", qwerty: 8) }
    static var keyV: CGKeyCode { keyCode(for: "v", qwerty: 9) }

    /// Results by input source id, then letter. A stored nil means the layout lacks the letter.
    private static var foundKeys: [String: [Character: CGKeyCode?]] = [:]

    /// Looks in the current layout, then the ASCII-capable one (for Russian, Greek and the like),
    /// then assumes QWERTY. Text Input Source calls must stay on the main thread.
    private static func keyCode(for letter: Character, qwerty: CGKeyCode) -> CGKeyCode {
        if let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
           let key = keyCode(for: letter, in: source) {
            return key
        }
        if let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
           let key = keyCode(for: letter, in: source) {
            return key
        }
        return qwerty
    }

    private static func keyCode(for letter: Character, in source: TISInputSource) -> CGKeyCode? {
        let id = TISGetInputSourceProperty(source, kTISPropertyInputSourceID).map {
            Unmanaged<CFString>.fromOpaque($0).takeUnretainedValue() as String
        }
        if let id, let known = foundKeys[id]?[letter] { return known }

        guard let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue()
        guard let bytes = CFDataGetBytePtr(data) else { return nil }
        let layout = UnsafeRawPointer(bytes).assumingMemoryBound(to: UCKeyboardLayout.self)
        let keyboardType = UInt32(LMGetKbdType())

        // The layout bytes belong to `source`, which must outlive the search.
        let key: CGKeyCode? = withExtendedLifetime(source) {
            ShortcutKeyFinder.keyCode(for: letter) { code in
                var deadKeys: UInt32 = 0
                var length: UniCharCount = 0
                var characters = [UniChar](repeating: 0, count: 4)
                let status = UCKeyTranslate(layout, code, UInt16(kUCKeyActionDown), UInt32(cmdKey >> 8),
                                            keyboardType, OptionBits(kUCKeyTranslateNoDeadKeysMask),
                                            &deadKeys, UniCharCount(4), &length, &characters)
                guard status == noErr, length > 0 else { return nil }
                return String(utf16CodeUnits: characters, count: Int(length))
            }
        }
        if let id { foundKeys[id, default: [:]].updateValue(key, forKey: letter) }
        return key
    }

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
