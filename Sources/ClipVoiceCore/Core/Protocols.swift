import CoreGraphics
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
    /// Removes every entry. Pins stay.
    func clear()
    /// Adds text that ClipVoice produced itself, as item 1. Returns false if it was ignored.
    @discardableResult
    func addText(_ text: String, sourceApp: String?) -> Bool
    /// Loads what an entry holds. Throws itemUnavailable if its image or files are gone.
    func pasteContent(for item: ClipItem) async throws -> PasteContent
    /// nil if there is no pin with this number.
    func pin(number: Int) -> PinnedClip?
    /// Pins a copy of an entry under the lowest free number and returns that number.
    /// If the same content is already pinned, returns the existing number. nil if the id is unknown.
    @discardableResult
    func pinItem(id: UUID) -> Int?
    /// Returns false if there is no pin with this number. Other pins keep their numbers.
    @discardableResult
    func unpin(number: Int) -> Bool
}

// MARK: T3 Paste

@MainActor
public protocol PasteServicing: AnyObject {
    /// Presses Cmd+C in the target app and waits until the pasteboard changes.
    /// Throws accessibilityDenied, noTargetApp or nothingSelected.
    func copySelection() async throws
    /// Writes to the general pasteboard with the internal marker, so history ignores it.
    func putOnPasteboard(_ content: PasteContent)
    /// Puts the content on the pasteboard and presses Cmd+V in the target app.
    /// Throws accessibilityDenied or noTargetApp.
    func paste(_ content: PasteContent) async throws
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

@MainActor
public protocol SoundCuePlaying: AnyObject {
    /// Does nothing while `settings.soundCuesEnabled` is false.
    func play(_ cue: SoundCue)
}

// MARK: T6 UI

@MainActor
public protocol ListPanelPresenting: AnyObject {
    var isVisible: Bool { get }
    func show()
    func hide()
    /// Shows the panel with only matching entries, which keep their numbers. nil removes the filter
    /// and does not show a hidden panel.
    func search(_ query: String?)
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
    /// Saves an edited copy as a new file at the front of `model`; the original stays. Throws saveFailed.
    @discardableResult
    func saveEdited(_ image: CGImage, scale: CGFloat, of original: ScreenshotItem) async throws -> ScreenshotItem
}

// MARK: U7 Text in screenshots

@MainActor
public protocol TextRecognizing: AnyObject {
    /// Lines in reading order. Works offline. Throws itemUnavailable or noTextFound.
    func text(in imageURL: URL) async throws -> String
}

// MARK: U8 Markup editor

@MainActor
public protocol MarkupEditing: AnyObject {
    /// Opens the editor, or brings it to the front if this screenshot is already being edited.
    func edit(_ item: ScreenshotItem)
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
    func pinItem(id: UUID)
    /// Not saved: listening is never paused after a restart.
    func setListeningPaused(_ paused: Bool)
    func showGuide()
    func showMainWindow()
    func showSettings()
    func requestPermission(_ kind: PermissionKind)
    func quit()
}
