import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var coordinator: AppCoordinator?
    private var isAskingToQuit = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApplication.shared.mainMenu = makeMainMenu()
        let coordinator = AppCoordinator()
        self.coordinator = coordinator
        coordinator.launch()
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        coordinator?.refreshPermissions()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        coordinator?.showMainWindow()
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let coordinator else { return .terminateNow }
        let count = coordinator.unsavedEditors.count
        guard count > 0 else { return .terminateNow }
        // A second request, for example from logging out, while the question is open.
        guard !isAskingToQuit else { return .terminateCancel }
        isAskingToQuit = true
        defer { isAskingToQuit = false }

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = count == 1
            ? "A screenshot has unsaved changes."
            : "\(count) screenshots have unsaved changes."
        alert.informativeText = "If you quit now, the changes are lost. "
            + "Review them to save or discard each one, then quit again."
        alert.addButton(withTitle: "Review Changes…")
        alert.addButton(withTitle: "Quit Without Saving").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        sender.activate()
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            coordinator.reviewUnsavedEditors()
            return .terminateCancel
        case .alertSecondButtonReturn:
            return .terminateNow
        default:
            return .terminateCancel
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        coordinator?.shutDown()
    }

    // MARK: Main menu

    /// Not visible for a menu-bar app, but its shortcuts work in our windows and text fields.
    private func makeMainMenu() -> NSMenu {
        let appMenu = NSMenu(title: "ClipVoice")
        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        appMenu.addItem(settingsItem)
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit ClipVoice", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        let fileMenu = NSMenu(title: "File")
        fileMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")

        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")

        let mainMenu = NSMenu()
        for menu in [appMenu, fileMenu, editMenu] {
            let item = NSMenuItem(title: menu.title, action: nil, keyEquivalent: "")
            item.submenu = menu
            mainMenu.addItem(item)
        }
        return mainMenu
    }

    @objc private func openSettings() { coordinator?.showSettings() }
}
