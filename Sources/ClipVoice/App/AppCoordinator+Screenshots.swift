import AppKit
import ClipVoiceCore

/// Screenshots, areas, text in screenshots (U7) and markup (U8).
extension AppCoordinator {
    func runScreenshots(_ command: VoiceCommand) async throws {
        switch command {
        case .screenshot:
            if let saved = Displays.usable(settings.screenshotArea) {
                await area.flash(saved, duration: 0.7)
                try await capture(saved)
            } else {
                try await changeArea()
            }
        case .changeArea:
            try await changeArea()
        case .copyScreenshotText, .saveArea, .deleteArea, .screenshotOf:
            throw FeatureNotBuiltYet()     // U7
        case .editScreenshot:
            shots.reload()
            guard let latest = shots.model.items.first else { throw ClipVoiceError.noScreenshot }
            markup.edit(latest)
        default:
            break
        }
    }

    /// From the strip's menu.
    func copyText(of item: ScreenshotItem) {
        enqueue { throw FeatureNotBuiltYet() }     // U7
    }

    /// Returns false if there is no box to confirm.
    @discardableResult
    func takeIt() -> Bool {
        guard area.isSelecting else { return false }
        if area.confirm() { return true }
        hud.show("Draw an area first", isError: true)
        return false
    }

    func capture(_ target: ScreenArea) async throws {
        try await shots.capture(target)
        hud.show("Screenshot saved", isError: false)
    }

    func changeArea() async throws {
        // Our own windows must not cover what the user wants to select.
        let keyWindow = NSApplication.shared.keyWindow
        let hidden = [main.window, prefs.window].compactMap { $0 }.filter { $0.isVisible }
        for window in hidden { window.orderOut(nil) }
        defer {
            for window in hidden { window.orderFront(nil) }
            if NSApplication.shared.isActive, let keyWindow, hidden.contains(keyWindow) {
                keyWindow.makeKeyAndOrderFront(nil)
            }
        }

        let result = await area.select(initial: Displays.usable(settings.screenshotArea))
        guard case .confirmed(let chosen) = result else { return }
        settings.screenshotArea = chosen
        try await capture(chosen)
    }
}
