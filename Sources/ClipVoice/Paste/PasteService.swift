import AppKit
import ApplicationServices
import ClipVoiceCore

/// Copies from and pastes into the app the user is working in.
@MainActor
final class PasteService: PasteServicing {
    private var lastOtherApp: NSRunningApplication?
    private var activationObserver: NSObjectProtocol?
    /// Finishes when the most recently queued operation has finished.
    private var queueTail: Task<Void, Never>?

    init() {
        remember(NSWorkspace.shared.frontmostApplication)
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] notification in
            let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated {
                self?.remember(app)
            }
        }
    }

    func copySelection() async throws {
        try await enqueue {
            try await self.prepareTarget()
            let pasteboard = NSPasteboard.general
            let before = pasteboard.changeCount
            try self.send(PasteKeySender.keyC)
            let clock = ContinuousClock()
            let deadline = clock.now + .milliseconds(800)
            while pasteboard.changeCount == before {
                guard clock.now < deadline else { throw ClipVoiceError.nothingSelected }
                try? await Task.sleep(for: .milliseconds(20))
            }
        }
    }

    func putOnPasteboard(_ content: PasteContent) {
        var items: [NSPasteboardItem] = []
        switch content {
        case .text(let text):
            let item = NSPasteboardItem()
            item.setString(text, forType: .string)
            items = [item]
        case .image(let png):
            let item = NSPasteboardItem()
            item.setData(png, forType: .png)
            // Some apps only take TIFF.
            if let tiff = NSImage(data: png)?.tiffRepresentation { item.setData(tiff, forType: .tiff) }
            items = [item]
        case .files(let urls):
            items = urls.map { url in
                let item = NSPasteboardItem()
                item.setString(url.absoluteString, forType: .fileURL)
                return item
            }
        }
        items.first?.setString("", forType: PasteboardMarkers.internalWrite)
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.writeObjects(items)
    }

    func paste(_ content: PasteContent) async throws {
        try await enqueue {
            try await self.prepareTarget()
            self.putOnPasteboard(content)
            try? await Task.sleep(for: .milliseconds(50))
            try self.send(PasteKeySender.keyV)
            // Let the target read the pasteboard before a queued call replaces it.
            try? await Task.sleep(for: .milliseconds(150))
        }
    }

    /// Runs operations one at a time, in call order.
    private func enqueue(_ operation: @escaping @MainActor () async throws -> Void) async throws {
        let previous = queueTail
        let task = Task<Void, Error> { @MainActor in
            await previous?.value
            try await operation()
        }
        queueTail = Task<Void, Never> {
            _ = await task.result
        }
        try await task.value
    }

    private func isOwnApp(_ app: NSRunningApplication) -> Bool {
        app.processIdentifier == ProcessInfo.processInfo.processIdentifier
    }

    private func remember(_ app: NSRunningApplication?) {
        guard let app, !isOwnApp(app) else { return }
        lastOtherApp = app
    }

    /// Checks permission, brings the target app to the front and waits for modifier keys.
    private func prepareTarget() async throws {
        guard AXIsProcessTrusted() else { throw ClipVoiceError.accessibilityDenied }
        var target = NSWorkspace.shared.frontmostApplication
        if let front = target, isOwnApp(front) { target = nil }
        guard let app = target ?? lastOtherApp, !app.isTerminated else { throw ClipVoiceError.noTargetApp }

        if !isFrontmost(app) {
            // Cooperative activation: hand over our activation if we have it.
            NSApplication.shared.yieldActivation(to: app)
            _ = app.activate()
            let clock = ContinuousClock()
            let deadline = clock.now + .seconds(1)
            while !isFrontmost(app) {
                guard clock.now < deadline else { throw ClipVoiceError.noTargetApp }
                try? await Task.sleep(for: .milliseconds(20))
            }
            // Give its window a moment to take keyboard focus.
            try? await Task.sleep(for: .milliseconds(50))
        }
        await PasteKeySender.waitForModifierRelease()
    }

    private func isFrontmost(_ app: NSRunningApplication) -> Bool {
        NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier
    }

    private func send(_ key: CGKeyCode) throws {
        guard PasteKeySender.sendCommand(key) else { throw ClipVoiceError.accessibilityDenied }
    }
}
