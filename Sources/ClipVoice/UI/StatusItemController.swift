import AppKit
import ClipVoiceCore
import Combine

@MainActor
final class StatusItemController: NSObject, NSMenuDelegate {
    private let store: HistoryStore
    private let state: AppState
    private let settings: AppSettings
    private let actions: AppActions
    private let statusItem: NSStatusItem
    private var statusObserver: AnyCancellable?

    init(store: HistoryStore, state: AppState, settings: AppSettings, actions: AppActions) {
        self.store = store
        self.state = state
        self.settings = settings
        self.actions = actions
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()

        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self
        statusItem.menu = menu

        // Fires at once with the current value, then with each new one.
        statusObserver = state.$listening
            .removeDuplicates()
            .sink { [weak self] status in self?.updateIcon(status) }
    }

    private func updateIcon(_ status: ListeningStatus) {
        guard let button = statusItem.button else { return }
        let title = "ClipVoice: " + MainStatusText.title(status)
        var image = NSImage(systemSymbolName: MainStatusText.symbol(status), accessibilityDescription: title)
        if status == .listening {
            let red = NSImage.SymbolConfiguration(paletteColors: [.systemRed])
            image = image?.withSymbolConfiguration(red) ?? image
            image?.isTemplate = false
        } else {
            image?.isTemplate = true
        }
        button.image = image
        button.toolTip = title
        button.setAccessibilityLabel(title)
    }

    // MARK: Menu, rebuilt each time it opens

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let status = NSMenuItem(title: statusLine(), action: nil, keyEquivalent: "")
        status.isEnabled = false
        menu.addItem(status)
        if store.lockedMessage != nil {
            menu.addItem(makeItem("Saved History Is Locked…", "lock", #selector(openMainWindow)))
        }

        let listening = makeItem("Listening", nil, #selector(toggleListening))
        listening.state = settings.listeningEnabled ? .on : .off
        menu.addItem(listening)

        if settings.listeningEnabled {
            let isPaused = state.listening == .paused
            let pause = makeItem(isPaused ? "Resume Listening" : "Pause Listening", nil,
                                 isPaused ? #selector(resumeListening) : #selector(pauseListening))
            // There is nothing to pause while the model loads or listening has failed.
            switch state.listening {
            case .preparing, .failed, .off: pause.isEnabled = false
            case .ready, .listening, .paused: break
            }
            menu.addItem(pause)
        }

        menu.addItem(.separator())
        menu.addItem(makeItem("Show List", "list.number", #selector(showList)))
        menu.addItem(.separator())
        menu.addItem(makeItem("Take Screenshot", "camera.viewfinder", #selector(takeScreenshot)))
        menu.addItem(makeItem("Change Area", "crop", #selector(changeArea)))
        menu.addItem(makeItem("Open Screenshots", "photo.on.rectangle.angled", #selector(openScreenshots)))
        menu.addItem(.separator())
        menu.addItem(makeItem("Open ClipVoice", "macwindow", #selector(openMainWindow)))
        menu.addItem(makeItem("Show Guide", "questionmark.circle", #selector(openGuide)))
        menu.addItem(makeItem("Settings…", "gearshape", #selector(openSettings), key: ","))
        menu.addItem(.separator())
        menu.addItem(makeItem("Quit ClipVoice", nil, #selector(quitApp), key: "q"))
    }

    private func statusLine() -> String {
        let status = state.listening
        let line: String
        switch status {
        case .preparing(let message), .failed(let message):
            line = message
        case .ready:
            line = "Ready. " + MainStatusText.detail(status, mode: settings.listeningMode, holdKey: settings.holdKey)
        case .off, .listening, .paused:
            line = MainStatusText.title(status)
        }
        return line.count > 70 ? String(line.prefix(70)) + "…" : line
    }

    private func makeItem(_ title: String, _ symbol: String?, _ action: Selector, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        item.isEnabled = true
        if let symbol {
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        }
        return item
    }

    @objc private func toggleListening() { actions.setListeningEnabled(!settings.listeningEnabled) }
    @objc private func pauseListening() { actions.setListeningPaused(true) }
    @objc private func resumeListening() { actions.setListeningPaused(false) }
    @objc private func showList() { actions.perform(.showList) }
    @objc private func takeScreenshot() { actions.perform(.screenshot) }
    @objc private func changeArea() { actions.perform(.changeArea) }
    @objc private func openScreenshots() { actions.perform(.openScreenshots) }
    @objc private func openMainWindow() { actions.showMainWindow() }
    @objc private func openGuide() { actions.showGuide() }
    @objc private func openSettings() { actions.showSettings() }
    @objc private func quitApp() { actions.quit() }
}
