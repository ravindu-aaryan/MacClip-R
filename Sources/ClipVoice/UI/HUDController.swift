import AppKit
import ClipVoiceCore
import SwiftUI

@MainActor
final class HUDController: HUDPresenting {
    private var panel: OverlayPanel?
    private var hideTask: Task<Void, Never>?

    init() {}

    func show(_ message: String, isError: Bool) {
        hideTask?.cancel()
        removePanel()
        guard let screen = Displays.active else { return }

        // A fixed transparent window; the capsule sizes itself inside it. Clicks pass through.
        let visible = screen.visibleFrame
        let width = min(560, visible.width)
        let frame = NSRect(x: (visible.midX - width / 2).rounded(), y: visible.minY + 24,
                           width: width, height: 160)
        // Above the area overlay, which uses .screenSaver, so its messages can be read.
        let level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
        let panel = OverlayPanel(frame: frame, allowsKey: false, level: level)
        panel.ignoresMouseEvents = true
        let hosting = NSHostingView(rootView: HUDMessageView(message: message, isError: isError))
        hosting.sizingOptions = []
        panel.contentView = hosting
        panel.setFrame(frame, display: true)
        panel.orderFrontRegardless()
        self.panel = panel
        announce(message)

        hideTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(isError ? 3 : 1.5))
            guard !Task.isCancelled else { return }
            self?.fadeOut()
            try? await Task.sleep(for: .seconds(0.25))
            guard !Task.isCancelled else { return }
            self?.removePanel()
        }
    }

    private func fadeOut() {
        guard let panel else { return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.2
            panel.animator().alphaValue = 0
        }
    }

    private func removePanel() {
        panel?.orderOut(nil)
        panel = nil
    }

    /// VoiceOver cannot focus a panel that disappears, so read the message aloud.
    private func announce(_ message: String) {
        NSAccessibility.post(element: NSApplication.shared, notification: .announcementRequested, userInfo: [
            .announcement: message,
            .priority: NSAccessibilityPriorityLevel.high.rawValue,
        ])
    }
}

private struct HUDMessageView: View {
    let message: String
    let isError: Bool

    var body: some View {
        HStack(spacing: 10) {
            if isError {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .accessibilityHidden(true)
            }
            Text(message)
                .lineLimit(3)
                .multilineTextAlignment(.leading)
        }
        .font(.system(size: 15, weight: .medium))
        .padding(.horizontal, 22)
        .padding(.vertical, 13)
        .glassEffect(.regular, in: Capsule())
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
    }
}
