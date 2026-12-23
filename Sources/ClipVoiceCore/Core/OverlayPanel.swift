import AppKit

/// Borderless panel that floats over every Space and never activates ClipVoice.
/// Used by the list panel, HUD, area overlay and screenshot strip.
public final class OverlayPanel: NSPanel {
    private let allowsKey: Bool

    /// - Parameter allowsKey: true lets it receive Return/Esc while the other app stays active.
    public init(frame: NSRect, allowsKey: Bool = false, level: NSWindow.Level = .statusBar) {
        self.allowsKey = allowsKey
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        self.level = level
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isMovable = false
        animationBehavior = .none
    }

    public override var canBecomeKey: Bool { allowsKey }
    public override var canBecomeMain: Bool { false }
}
