import AppKit
import ClipVoiceCore

/// Watches one modifier key, in other apps (global) and in our own windows (local).
/// The global monitor needs the Accessibility permission. Events are only observed, never changed.
@MainActor
final class HoldKeyMonitor {
    private let key: HoldKey
    private let onDown: () -> Void
    private let onUp: () -> Void
    /// Another key or a mouse button was pressed while the hold key was down.
    private let onInterrupt: () -> Void
    private var monitors: [Any] = []
    private var isDown = false

    init(key: HoldKey, onDown: @escaping () -> Void, onUp: @escaping () -> Void, onInterrupt: @escaping () -> Void) {
        self.key = key
        self.onDown = onDown
        self.onUp = onUp
        self.onInterrupt = onInterrupt
    }

    func start() {
        stop()
        let mask: NSEvent.EventTypeMask = [.flagsChanged, .keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] event in
            self?.receive(event)
        }) {
            monitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            self?.receive(event)
            return event
        }) {
            monitors.append(local)
        }
    }

    func stop() {
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors = []
        isDown = false
    }

    // Event monitors are always called on the main thread.
    private nonisolated func receive(_ event: NSEvent) {
        let isFlags = event.type == .flagsChanged
        let keyCode: UInt16 = isFlags ? event.keyCode : 0
        let flags = event.modifierFlags.rawValue
        MainActor.assumeIsolated {
            handle(isFlags: isFlags, keyCode: keyCode, flags: flags)
        }
    }

    private func handle(isFlags: Bool, keyCode: UInt16, flags: UInt) {
        guard isFlags else {
            if isDown { onInterrupt() }
            return
        }
        let held = flags & key.flagMask != 0
        if !isDown, keyCode == key.keyCode, held {
            isDown = true
            onDown()
        } else if isDown, !held {
            // Any flags event without our bit counts, so a missed key-up cannot leave the mic on.
            isDown = false
            onUp()
        }
    }
}
