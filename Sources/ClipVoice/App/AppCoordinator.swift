import AppKit
import ClipVoiceCore

/// Creates every part, connects them and runs commands. The only writer of `AppState`.
@MainActor
final class AppCoordinator: AppActions {
    private let settings: AppSettings
    private let state: AppState
    private let permissions: PermissionCenter
    private let history: HistoryStoring
    private let paste: PasteServicing
    private let parser: CommandParser
    private let voice: VoiceListening
    private let area: AreaSelecting
    private let shots: ScreenshotServicing
    private let strip: ScreenshotStripController
    private let hud: HUDPresenting

    // Lazy, because these need `self`.
    private lazy var main = MainWindowController(history: history.model, state: state,
                                                 settings: settings, actions: self)
    private lazy var menu = StatusItemController(state: state, settings: settings, actions: self)
    private lazy var list = ListPanelController(history: history.model, settings: settings, actions: self)
    private lazy var prefs = SettingsWindowController(settings: settings, state: state, actions: self)

    /// Finishes when the most recently queued command has finished.
    private var queueTail: Task<Void, Never>?
    private var permissionTimer: Timer?

    init() {
        let settings = AppSettings()
        let shots = ScreenshotService(settings: settings)
        self.settings = settings
        self.shots = shots
        state = AppState()
        permissions = PermissionCenter()
        history = HistoryStore(settings: settings)
        paste = PasteService()
        parser = CommandParser()
        voice = VoiceListener(settings: settings, contextualPhrases: CommandParser.contextualPhrases)
        area = AreaSelector()
        strip = ScreenshotStripController(settings: settings, model: shots.model)
        hud = HUDController()
    }

    // MARK: Lifecycle

    func launch() {
        _ = menu     // installs the menu bar item
        strip.onOpenSettings = { [weak self] in self?.showSettings() }
        voice.onStatus = { [weak self] status in self?.state.listening = status }
        voice.onPartial = { [weak self] text in self?.showPartial(text) }
        voice.onUtterance = { [weak self] utterance in self?.heard(utterance) }

        state.permissions = permissions.allStates()
        history.start()
        if settings.listeningEnabled { voice.start() }
        if state.permissions.values.contains(where: { $0 != .granted }) { main.show() }

        let timer = Timer(timeInterval: 3, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshPermissions() }
        }
        RunLoop.main.add(timer, forMode: .common)
        permissionTimer = timer
    }

    func shutDown() {
        permissionTimer?.invalidate()
        permissionTimer = nil
        voice.stop()
        history.stop()
    }

    func refreshPermissions() {
        let old = state.permissions
        let new = permissions.allStates()
        guard new != old else { return }
        state.permissions = new
        let needed: [PermissionKind] = [.microphone, .speechRecognition, .accessibility]
        let newlyGranted = needed.contains { new[$0] == .granted && old[$0] != .granted }
        if newlyGranted, settings.listeningEnabled { voice.start() }
    }

    // MARK: Voice

    private func showPartial(_ text: String) {
        if state.partialText != text { state.partialText = text }
    }

    private func heard(_ utterance: Utterance) {
        state.lastHeard = utterance.text
        if let command = parser.parse(utterance) {
            perform(command)
        } else if settings.listeningMode == .holdToTalk {
            hud.show("Didn't understand “\(utterance.text)”", isError: true)
        }
    }

    // MARK: Commands

    func perform(_ command: VoiceCommand) {
        // These act on a selection that is waiting inside the queue, so they cannot be queued.
        switch command {
        case .takeIt:
            takeIt()
        case .cancel:
            cancel()
        case .screenshot where area.isSelecting:
            takeIt()
        case .changeArea where area.isSelecting:
            break
        default:
            enqueue { try await self.run(command) }
        }
    }

    /// Runs work one at a time, in arrival order. Errors go to the HUD.
    private func enqueue(_ work: @escaping @MainActor () async throws -> Void) {
        let previous = queueTail
        queueTail = Task { @MainActor [hud] in
            await previous?.value
            do {
                try await work()
            } catch {
                hud.show(error.localizedDescription, isError: true)
            }
        }
    }

    private func run(_ command: VoiceCommand) async throws {
        switch command {
        case .copySelection:
            try await paste.copySelection()
            // The app clears the clipboard before it fills it; let it finish.
            try? await Task.sleep(for: .milliseconds(50))
            history.captureNow(userInitiated: true)
        case .pasteLatest:
            try await pasteItem(number: 1)
        case .pasteItem(let number), .copyItem(let number):
            try await pasteItem(number: number)
        case .showList:
            list.show()
        case .hideList:
            list.hide()
        case .screenshot:
            if let saved = Displays.usable(settings.screenshotArea) {
                await area.flash(saved, duration: 0.7)
                try await capture(saved)
            } else {
                try await changeArea()
            }
        case .changeArea:
            try await changeArea()
        case .openScreenshots:
            shots.reload()
            strip.show()
        case .takeIt, .cancel:
            break     // handled in perform()
        }
    }

    private func pasteItem(number: Int) async throws {
        guard let item = history.item(number: number) else {
            throw history.model.items.isEmpty ? ClipVoiceError.historyEmpty : ClipVoiceError.itemNotFound(number)
        }
        try await paste.paste(item.text)
    }

    private func takeIt() {
        guard area.isSelecting else { return }
        if !area.confirm() { hud.show("Draw an area first", isError: true) }
    }

    private func cancel() {
        if area.isSelecting {
            area.cancel()
        } else if strip.isVisible {
            strip.hide()
        } else if list.isVisible {
            list.hide()
        }
    }

    private func capture(_ target: ScreenArea) async throws {
        try await shots.capture(target)
        hud.show("Screenshot saved", isError: false)
    }

    private func changeArea() async throws {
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

    // MARK: Other actions

    func setListeningEnabled(_ enabled: Bool) {
        settings.listeningEnabled = enabled
        if enabled { voice.start() } else { voice.stop() }
    }

    func pasteItem(id: UUID) {
        guard let text = itemText(id) else { return }
        enqueue { try await self.paste.paste(text) }
    }

    func copyItem(id: UUID) {
        guard let text = itemText(id) else { return }
        enqueue { self.paste.putOnPasteboard(text) }
    }

    private func itemText(_ id: UUID) -> String? {
        history.model.items.first { $0.id == id }?.text
    }

    func deleteItem(id: UUID) { history.remove(id: id) }
    func clearHistory() { history.clear() }
    func showMainWindow() { main.show() }
    func showSettings() { prefs.show() }

    func requestPermission(_ kind: PermissionKind) {
        Task { @MainActor in
            await permissions.request(kind)
            refreshPermissions()
        }
    }

    func quit() { NSApplication.shared.terminate(nil) }
}
