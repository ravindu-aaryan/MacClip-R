import AppKit
import ClipVoiceCore
import Combine

/// Creates every part, connects them and runs commands. The only writer of `AppState`.
///
/// Each feature's commands live in its own extension file (`+Voice`, `+History`, `+Screenshots`), so that
/// features can be built side by side. Properties are internal only for those files.
@MainActor
final class AppCoordinator: AppActions {
    let settings: AppSettings
    let state: AppState
    let permissions: PermissionCenter
    let history: HistoryStore
    let paste: PasteServicing
    let parser: CommandParser
    let voice: VoiceListening
    let area: AreaSelecting
    let shots: ScreenshotServicing
    let strip: ScreenshotStripController
    let hud: HUDPresenting
    let sounds: SoundCuePlaying
    let textReader: TextRecognizing
    let markup: MarkupEditing

    /// What the listener last reported. `state.listening` differs while paused.
    var listenerStatus: ListeningStatus = .off
    var isListeningPaused = false
    /// When only the wake word was heard; the command may follow as its own phrase.
    var wakeWordHeardAt: Date?

    // Lazy, because these need `self`.
    lazy var main = MainWindowController(store: history, state: state,
                                         settings: settings, actions: self)
    lazy var menu = StatusItemController(store: history, state: state, settings: settings, actions: self)
    lazy var list = ListPanelController(history: history.model, settings: settings, actions: self)
    lazy var guide = GuideWindowController(history: history.model, state: state,
                                           settings: settings, actions: self)
    lazy var prefs = SettingsWindowController(settings: settings, state: state, actions: self)

    /// Finishes when the most recently queued command has finished.
    private var queueTail: Task<Void, Never>?
    private var permissionTimer: Timer?
    private var lockObserver: AnyCancellable?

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
        sounds = SoundCuePlayer(settings: settings)
        textReader = ScreenshotTextReader()
        markup = MarkupController(shots: shots)
    }

    // MARK: Lifecycle

    func launch() {
        _ = menu     // installs the menu bar item
        strip.onOpenSettings = { [weak self] in self?.showSettings() }
        strip.onCopyText = { [weak self] item in self?.copyText(of: item) }
        strip.onEdit = { [weak self] item in self?.markup.edit(item) }
        voice.onStatus = { [weak self] status in self?.listenerStatusChanged(status) }
        voice.onPartial = { [weak self] text in self?.showPartial(text) }
        voice.onUtterance = { [weak self] utterance in self?.heard(utterance) }

        state.permissions = permissions.allStates()
        history.start()
        if settings.listeningEnabled { voice.start() }
        showFirstWindow()

        // Copies are lost on quitting then, so say it. This can come late, after a Keychain prompt.
        lockObserver = history.$lockedMessage
            .compactMap { $0 }
            .first()
            .receive(on: DispatchQueue.main)     // the property is set after this fires
            .sink { [weak self] _ in self?.historyIsLocked() }

        let timer = Timer(timeInterval: 3, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshPermissions() }
        }
        RunLoop.main.add(timer, forMode: .common)
        permissionTimer = timer
    }

    private func showFirstWindow() {
        let needsPermission = state.permissions.values.contains { $0 != .granted }
        // The saved history may still be loading, so look for its file too.
        let isNewUser = history.model.items.isEmpty && history.model.pins.isEmpty
            && !FileManager.default.fileExists(atPath: AppPaths.historyFile.path)
        if !settings.hasSeenGuide, needsPermission || isNewUser {
            guide.show()
        } else if needsPermission {
            main.show()
        }
    }

    private func historyIsLocked() {
        // The guide stays in front; the menu bar and the main window keep showing the message.
        if !guide.isVisible { main.show() }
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
        case .saveArea where area.isSelecting:
            // Confirm the box being drawn; saving is queued behind it.
            if takeIt() { enqueue { try await self.run(command) } }
        case .pauseListening:
            setListeningPaused(true)
        case .resumeListening:
            setListeningPaused(false)
        default:
            enqueue { try await self.run(command) }
        }
    }

    /// Runs work one at a time, in arrival order. Errors go to the HUD.
    func enqueue(_ work: @escaping @MainActor () async throws -> Void) {
        let previous = queueTail
        queueTail = Task { @MainActor [hud, sounds] in
            await previous?.value
            do {
                try await work()
            } catch {
                hud.show(error.localizedDescription, isError: true)
                sounds.play(.failed)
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
        case .openScreenshots:
            shots.reload()
            strip.show()
        case .pinItem, .unpin, .pastePin, .searchHistory, .clearSearch:
            try await runHistory(command)
        case .screenshot, .changeArea, .copyScreenshotText, .saveArea, .deleteArea, .screenshotOf, .editScreenshot:
            // The guide must not cover what the user wants to select.
            let hidesGuide = guide.isVisible && startsSelection(command)
            if hidesGuide { guide.hide() }
            defer { if hidesGuide { guide.unhide() } }
            try await runScreenshots(command)
        case .takeIt, .cancel, .pauseListening, .resumeListening:
            break     // handled in perform()
        }
    }

    private func startsSelection(_ command: VoiceCommand) -> Bool {
        command == .changeArea || (command == .screenshot && Displays.usable(settings.screenshotArea) == nil)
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

    // MARK: Other actions

    func showMainWindow() { main.show() }
    func showSettings() { prefs.show() }
    func showGuide() { guide.show() }

    func requestPermission(_ kind: PermissionKind) {
        Task { @MainActor in
            await permissions.request(kind)
            refreshPermissions()
        }
    }

    // MARK: Quitting

    /// Markup editors whose changes would be lost.
    var unsavedEditors: [NSWindow] {
        NSApplication.shared.windows.filter {
            // Editors are hidden while an area is drawn. Otherwise a hidden one was closed without saving.
            $0 is MarkupWindow && $0.isDocumentEdited && ($0.isVisible || $0.isMiniaturized || area.isSelecting)
        }
    }

    /// Each editor asks Save / Don't Save / Cancel, as when it is closed.
    func reviewUnsavedEditors() {
        let editors = unsavedEditors
        if area.isSelecting { area.cancel() }
        NSApplication.shared.activate()
        for editor in editors {
            if editor.isMiniaturized { editor.deminiaturize(nil) }
            editor.makeKeyAndOrderFront(nil)
            if editor.attachedSheet == nil { editor.performClose(nil) }
        }
    }

    func quit() { NSApplication.shared.terminate(nil) }
}
