import Foundation

// Every protocol is @MainActor: call and implement on the main thread. Slow work (encoding, disk,
// recognition) hops off internally and comes back before returning or calling a closure.

// MARK: T2 History

@MainActor
public protocol HistoryStoring: AnyObject {
    var model: HistoryModel { get }
    /// Begin watching the general pasteboard.
    func start()
    /// Stop watching and write pending changes to disk before returning.
    func stop()
    /// Check the pasteboard immediately. `userInitiated` reads even when macOS will ask for permission.
    func captureNow(userInitiated: Bool)
    /// 1-based; nil if out of range.
    func item(number: Int) -> ClipItem?
    func moveToTop(id: UUID)
    func remove(id: UUID)
    func clear()
}

// MARK: T3 Paste

@MainActor
public protocol PasteServicing: AnyObject {
    /// Presses Cmd+C in the target app and waits until the pasteboard changes.
    /// Throws accessibilityDenied, noTargetApp or nothingSelected.
    func copySelection() async throws
    /// Writes text to the general pasteboard with the internal marker, so history ignores it.
    func putOnPasteboard(_ text: String)
    /// Puts text on the pasteboard and presses Cmd+V in the target app.
    /// Throws accessibilityDenied or noTargetApp.
    func paste(_ text: String) async throws
}

// MARK: T5 Speech

@MainActor
public protocol VoiceListening: AnyObject {
    var onStatus: ((ListeningStatus) -> Void)? { get set }
    /// Live words; "" when a phrase ends.
    var onPartial: ((String) -> Void)? { get set }
    /// Called exactly once per spoken phrase.
    var onUtterance: ((Utterance) -> Void)? { get set }
    /// Safe to call again after a failure or while running.
    func start()
    /// Stops the microphone and key monitor and reports .off. Safe to call at any time.
    func stop()
}

// MARK: T6 UI

@MainActor
public protocol ListPanelPresenting: AnyObject {
    var isVisible: Bool { get }
    func show()
    func hide()
}

@MainActor
public protocol HUDPresenting: AnyObject {
    /// Brief message near the bottom of the active screen; replaces any current one.
    func show(_ message: String, isError: Bool)
}

// MARK: T10 Area

public enum AreaSelectionResult: Equatable, Sendable {
    case confirmed(ScreenArea)
    case cancelled
}

@MainActor
public protocol AreaSelecting: AnyObject {
    var isSelecting: Bool { get }
    /// Shows the editable box (or lets the user draw one when `initial` is nil) and waits for
    /// confirm or cancel. The overlay is gone before it returns. If already selecting, returns .cancelled.
    func select(initial: ScreenArea?) async -> AreaSelectionResult
    /// "take it". Returns false if there is no valid box yet; selection then stays open.
    @discardableResult
    func confirm() -> Bool
    /// "cancel". Does nothing when not selecting.
    func cancel()
    /// Outlines the area for `duration` seconds without taking focus or clicks, then removes it.
    func flash(_ area: ScreenArea, duration: TimeInterval) async
}

// MARK: T11 Capture

@MainActor
public protocol ScreenshotServicing: AnyObject {
    var model: ScreenshotsModel { get }
    /// Loads the saved index into `model`, dropping entries whose file is gone.
    func reload()
    /// Captures, saves to settings.saveFolder, and adds the result to the front of `model`.
    /// Throws screenRecordingDenied, displayUnavailable, captureFailed or saveFailed.
    @discardableResult
    func capture(_ area: ScreenArea) async throws -> ScreenshotItem
}

// MARK: T12 Strip

@MainActor
public protocol ScreenshotStripPresenting: AnyObject {
    var isVisible: Bool { get }
    /// Shows the strip at the top of the active screen; if visible, moves it there.
    func show()
    func hide()
}

// MARK: T7 App: what windows, menus and settings may ask the app to do

@MainActor
public protocol AppActions: AnyObject {
    /// Same path as a spoken command; errors go to the HUD.
    func perform(_ command: VoiceCommand)
    func setListeningEnabled(_ enabled: Bool)
    func pasteItem(id: UUID)
    func copyItem(id: UUID)
    func deleteItem(id: UUID)
    func clearHistory()
    func showMainWindow()
    func showSettings()
    func requestPermission(_ kind: PermissionKind)
    func quit()
}
