import AppKit
import ClipVoiceCore
import SwiftUI

@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private let settings: AppSettings
    private let state: AppState
    private let actions: AppActions
    private let loginItem = SettingsLoginItem()
    /// nil until first shown.
    private(set) var window: NSWindow?

    init(settings: AppSettings, state: AppState, actions: AppActions) {
        self.settings = settings
        self.state = state
        self.actions = actions
        super.init()
    }

    func show() {
        let window = self.window ?? makeWindow()
        self.window = window
        loginItem.refresh()
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 540, height: 640),
                              styleMask: [.titled, .closable, .resizable],
                              backing: .buffered, defer: false)
        window.title = "ClipVoice Settings"
        window.isReleasedWhenClosed = false
        window.delegate = self

        let view = SettingsView(settings: settings, state: state, loginItem: loginItem, actions: actions,
                                chooseFolder: { [weak self] in self?.chooseFolder() })
        let host = NSHostingView(rootView: view)
        host.sizingOptions = [.minSize]
        window.contentView = host

        let frameName = "ClipVoiceSettings"
        if !window.setFrameUsingName(frameName) { window.center() }
        window.setFrameAutosaveName(frameName)
        return window
    }

    private func chooseFolder() {
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = settings.saveFolder
        panel.message = "Choose where new screenshots are saved."
        panel.prompt = "Choose"
        let settings = self.settings
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            settings.saveFolder = url
        }
    }

    // MARK: NSWindowDelegate

    /// Also covers coming back from System Settings.
    func windowDidBecomeKey(_ notification: Notification) {
        loginItem.refresh()
    }

    /// Ends editing, so a number typed just before closing is stored.
    func windowWillClose(_ notification: Notification) {
        window?.makeFirstResponder(nil)
    }
}
