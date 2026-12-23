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
        case .copyScreenshotText:
            shots.reload()
            guard let latest = shots.model.items.first else { throw ClipVoiceError.noScreenshot }
            try await readText(of: latest)
        case .saveArea(let name):
            guard let current = Displays.usable(settings.screenshotArea) else { throw ClipVoiceError.noAreaToSave }
            settings.saveNamedArea(name, area: current)
            hud.show("Saved area “\(name)”", isError: false)
        case .deleteArea(let name):
            guard let named = settings.namedArea(name) else { throw ClipVoiceError.areaNotFound(name) }
            settings.removeNamedArea(id: named.id)
            hud.show("Deleted area “\(named.name)”", isError: false)
        case .screenshotOf(let name):
            guard let named = settings.namedArea(name) else { throw ClipVoiceError.areaNotFound(name) }
            guard let usable = Displays.usable(named.area) else { throw ClipVoiceError.displayUnavailable }
            await area.flash(usable, duration: 0.7)
            try await capture(usable)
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
        enqueue { try await self.readText(of: item) }
    }

    /// The text goes on the clipboard and becomes item 1, so "paste" pastes it.
    private func readText(of item: ScreenshotItem) async throws {
        hud.show("Reading text...", isError: false)
        let text = try await textReader.text(in: item.fileURL)
        paste.putOnPasteboard(.text(text))
        history.addText(text, sourceApp: "Screenshot")
        hud.show("Copied text from screenshot", isError: false)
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
        // An editor that shows a question stays, because hiding a window with a sheet confuses AppKit.
        let editors = NSApplication.shared.orderedWindows.reversed()
            .filter { $0 is MarkupWindow && $0.attachedSheet == nil }
        let hidden = ([main.window, prefs.window].compactMap { $0 } + editors).filter { $0.isVisible }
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
