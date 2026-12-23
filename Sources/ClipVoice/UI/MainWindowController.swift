import AppKit
import ClipVoiceCore
import SwiftUI

@MainActor
final class MainWindowController: NSObject, NSToolbarDelegate {
    private let store: HistoryStore
    private let state: AppState
    private let settings: AppSettings
    private let actions: AppActions
    /// nil until first shown.
    private(set) var window: NSWindow?

    private static let frameName = "ClipVoiceMainWindow"
    private static let screenshotsItem = NSToolbarItem.Identifier("ClipVoice.openScreenshots")
    private static let guideItem = NSToolbarItem.Identifier("ClipVoice.guide")
    private static let settingsItem = NSToolbarItem.Identifier("ClipVoice.settings")

    init(store: HistoryStore, state: AppState, settings: AppSettings, actions: AppActions) {
        self.store = store
        self.state = state
        self.settings = settings
        self.actions = actions
        super.init()
    }

    func show() {
        let window = self.window ?? makeWindow()
        self.window = window
        NSApplication.shared.activate()
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        // Activation is only a request; make sure the window is visible even if macOS declines it.
        window.orderFrontRegardless()
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 640),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = "ClipVoice"
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.moveToActiveSpace]

        // Installed before the frame is restored, because adding a toolbar changes the frame.
        let toolbar = NSToolbar(identifier: "ClipVoiceMainToolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        window.toolbarStyle = .unified
        window.toolbar = toolbar

        let hosting = NSHostingView(rootView: MainView(store: store, state: state,
                                                       settings: settings, actions: actions))
        hosting.sizingOptions = []
        window.contentView = hosting
        window.contentMinSize = NSSize(width: 440, height: 520)
        window.setContentSize(NSSize(width: 520, height: 640))

        if !window.setFrameUsingName(Self.frameName) { window.center() }
        window.setFrameAutosaveName(Self.frameName)
        return window
    }

    // MARK: Toolbar

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.flexibleSpace, Self.screenshotsItem, Self.guideItem, Self.settingsItem]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(_ toolbar: NSToolbar,
                 itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        switch itemIdentifier {
        case Self.screenshotsItem:
            return makeItem(itemIdentifier, title: "Open Screenshots", symbol: "photo.on.rectangle.angled",
                            action: #selector(openScreenshots))
        case Self.guideItem:
            return makeItem(itemIdentifier, title: "Show Guide", symbol: "questionmark.circle",
                            action: #selector(openGuide))
        case Self.settingsItem:
            return makeItem(itemIdentifier, title: "Settings", symbol: "gearshape",
                            action: #selector(openSettings))
        default:
            return nil
        }
    }

    private func makeItem(_ identifier: NSToolbarItem.Identifier, title: String, symbol: String,
                          action: Selector) -> NSToolbarItem {
        let item = NSToolbarItem(itemIdentifier: identifier)
        item.label = title
        item.toolTip = title
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
        item.isBordered = true
        item.target = self
        item.action = action
        return item
    }

    @objc private func openScreenshots() { actions.perform(.openScreenshots) }
    @objc private func openGuide() { actions.showGuide() }
    @objc private func openSettings() { actions.showSettings() }
}
