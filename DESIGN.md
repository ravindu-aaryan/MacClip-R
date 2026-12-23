# ClipVoice design

macOS 26+, SwiftPM, Swift 5 language mode, no third-party dependencies, no sandbox.
Bundle id `com.clipvoice.app`. Menu-bar app (`LSUIElement`), with a main window.

**Read first:** this section, your task's section, and all of `Sources/ClipVoiceCore/Core/`.
The protocols there are the contract. Do not edit Core, Package.swift, this file or another task's folder.
If a contract is wrong, report it; do not work around it silently.

## Layout and ownership

| Folder | Task | Module |
|---|---|---|
| `Sources/ClipVoiceCore/Core` | T1 (done) | ClipVoiceCore |
| `Sources/ClipVoiceCore/History`, `Tests/ClipVoiceCoreTests/History` | T2 | ClipVoiceCore |
| `Sources/ClipVoice/Paste` | T3 | ClipVoice |
| `Sources/ClipVoiceCore/Commands`, `Tests/ClipVoiceCoreTests/Commands` | T4 | ClipVoiceCore |
| `Sources/ClipVoice/Speech` | T5 | ClipVoice |
| `Sources/ClipVoice/UI` | T6 | ClipVoice |
| `Sources/ClipVoice/App` | T7 (replaces placeholder `main.swift`) | ClipVoice |
| `scripts`, `Resources` | T8 | - |
| `Sources/ClipVoice/Area` | T10 | ClipVoice |
| `Sources/ClipVoice/Capture` | T11 | ClipVoice |
| `Sources/ClipVoice/Strip` | T12 | ClipVoice |
| `Sources/ClipVoice/Settings` | T13 | ClipVoice |

`.gitkeep` files only keep empty folders; delete yours when you add sources.

## Rules for every task

- **Access:** in ClipVoiceCore, everything named here is `public`, including initializers. In ClipVoice, use the
  default (internal) access and `import ClipVoiceCore`. Everything not listed as API must be `private`/`fileprivate`,
  or carry your part's prefix (e.g. `StripThumbnailView`), because all executable folders share one namespace.
- **No helper extensions** on Apple types outside `private`/`fileprivate`, to avoid clashes.
- **Threading:** every class listed here is `@MainActor final class`. Do disk, encoding and recognition work off the
  main thread and return to it. Framework callbacks that arrive on other threads must be created in a `nonisolated`
  context and hop with `DispatchQueue.main.async` or `Task { @MainActor in }`.
- **Combine:** `$x` publishes before `x` changes. Use the value given to the sink.
- **Do not write `AppState`.** Only T7 does. `HistoryModel` is written only by T2, `ScreenshotsModel` only by T11.
- **Panels:** use Core's `OverlayPanel`. Show with `orderFrontRegardless()` (or `makeKeyAndOrderFront(nil)` when
  `allowsKey`). Never call `NSApp.activate` for a panel. In AppKit views inside panels, return true from
  `acceptsFirstMouse(for:)`. Host SwiftUI in `NSHostingView`.
- **macOS version:** the target is 26.0. Anything marked macOS 27 in Apple's docs (for example
  `AnalyzerInputConverter`) must not be used.
- No force unwraps on system results. No new files outside your folder.

## Coordinates

| Space | Origin | Used by |
|---|---|---|
| `ScreenArea.rect` | top-left of ITS display, y down, points | storage, `SCStreamConfiguration.sourceRect` |
| AppKit global | bottom-left of primary display, y up, points | `NSScreen.frame`, `NSWindow.frame`, mouse |
| Pixels | - | only `SCStreamConfiguration.width/height` = points x scale |

Convert only with `AreaGeometry`. Identify displays by UUID using `Displays`. An area lies on exactly one display.
Before using a saved area, call `Displays.usable(settings.screenshotArea)`; nil means "ask the user to draw one".

## Behaviour decisions

- Numbers: 1 = newest = `items[0]`.
- `paste N` and `copy N` are the SAME action (user-approved): paste item N at the cursor. Neither reorders the list.
- `paste` = item 1. Pasted text stays on the clipboard; the earlier clipboard is not restored.
- ClipVoice's own pasteboard writes carry `PasteboardMarkers.internalWrite`; history ignores them.
- Copying text already in the list moves it to the top (same id, new date); no duplicates.
- Screenshots never go to the clipboard or the text list. ClipVoice never deletes screenshot files.
- Screenshots leave out every ClipVoice window, so the outline cannot appear in them.
- Commands must match the WHOLE phrase. "I will copy that later" does nothing.

## Permission flow

`PermissionCenter` (Core) is owned by T7, which copies `allStates()` into `AppState.permissions` at launch, every 3 s,
and on app activation (assign only if changed). The main window shows a "Setup" section while any is not granted;
its buttons call `actions.requestPermission(kind)`. Nothing prompts at launch by itself.

| Permission | Needed by | If missing |
|---|---|---|
| Microphone, Speech Recognition | T5 | `.failed("Allow Microphone ...")`; T7 calls `start()` again once granted |
| Accessibility | T3, T5 hold key | T3 throws `accessibilityDenied`; T5 `.failed(...)` |
| Screen Recording | T11 | throws `screenRecordingDenied`; macOS may need an app restart after granting |
| Paste from Other Apps | T2 | see T2. Counts as granted until macOS has shown its first alert |

Apple's docs do not say whether `DictationTranscriber` needs Speech Recognition permission. We request it anyway.

---

## T2 History - `Sources/ClipVoiceCore/History`

Files: `HistoryList.swift`, `HistoryPersistence.swift`, `PasteboardReader.swift`, `HistoryStore.swift`; tests.

```swift
/// Pure logic.
public struct HistoryList: Equatable, Sendable {
    public private(set) var items: [ClipItem]
    public private(set) var limit: Int
    public init(items: [ClipItem] = [], limit: Int)          // trims to limit
    /// Returns false if the text was ignored (empty/whitespace only, or > 1_000_000 characters).
    @discardableResult public mutating func add(_ text: String, date: Date, sourceApp: String?) -> Bool
    public mutating func setLimit(_ limit: Int)               // drops oldest
    public mutating func moveToTop(id: UUID)
    public mutating func remove(id: UUID)
    public mutating func clear()
    public func item(number: Int) -> ClipItem?
}

public struct HistoryPersistence: Sendable {
    public init(fileURL: URL = AppPaths.historyFile)
    public func load() -> [ClipItem]                          // missing/corrupt -> []
    public func save(_ items: [ClipItem]) throws              // atomic, creates folder, file mode 0600
}

@MainActor public protocol PasteboardReading: AnyObject {     // faked in tests
    var changeCount: Int { get }
    var types: Set<NSPasteboard.PasteboardType> { get }       // union over all items; does not read content
    var accessBehavior: NSPasteboard.AccessBehavior { get }
    func readString() -> String?
}
@MainActor public final class GeneralPasteboardReader: PasteboardReading { public init() }

@MainActor public final class HistoryStore: HistoryStoring {
    public init(settings: AppSettings,
                persistence: HistoryPersistence = HistoryPersistence(),
                pasteboard: PasteboardReading? = nil)         // nil -> GeneralPasteboardReader()
}
```

Behaviour
- `init` loads the file into `model`. `start()` records the current `changeCount` (the existing clipboard content is not
  imported) and polls it every 0.4 s with a `Timer` in `.common` mode.
- On a change, in this order: return if `types` intersects `PasteboardMarkers.skipped`; return if there is no `.string`
  type; check access; read; `add` with `NSWorkspace.shared.frontmostApplication?.localizedName`.
- Access: `.alwaysAllow` and `.default` -> read (the first `.default` read may show Apple's alert). `.ask` -> read only if
  `userInitiated`, otherwise skip, so macOS does not alert on every copy. `.alwaysDeny` -> skip.
- A change is marked as seen even when skipped, so each is handled once. Exception: a change skipped only because of
  `.ask` may still be read by a later `captureNow(userInitiated: true)`.
- Observe `settings.$historyLimit`. Save 1 s after the last change, off the main thread, in order; `stop()` flushes now.
- If saving fails keep the list in memory. Never log clipboard text.

Acceptance (tests with a fake pasteboard and temp file): numbering; dedupe moves to top keeping id; limit; `moveToTop`;
persistence round trip and corrupt file; each skipped marker ignored without calling `readString`; `.ask` rules;
own writes ignored.

## T3 Paste - `Sources/ClipVoice/Paste`

Files: `PasteService.swift`, `KeySender.swift`.

```swift
@MainActor final class PasteService: PasteServicing { init() }
```

Behaviour
- Target app = frontmost app; if that is ClipVoice, the last other app that was active (track
  `NSWorkspace.didActivateApplicationNotification` from `init`; seed with the frontmost app). Then `activate()` it and
  wait up to 1 s until it is frontmost. None -> `noTargetApp`.
- Check `AXIsProcessTrusted()` first -> `accessibilityDenied`. Do not prompt.
- Before sending keys, wait up to 0.5 s for Shift/Control/Option/Command to be released
  (`CGEventSource.flagsState(.combinedSessionState)`), because the hold key may still be down.
- Send key down and up with `CGEvent(keyboardEventSource:virtualKey:keyDown:)`, flags set to exactly `.maskCommand`,
  posted to `.cghidEventTap`. C = 8, V = 9 (QWERTY key positions; other layouts are not supported).
- `copySelection()`: remember `NSPasteboard.general.changeCount`, send Cmd+C, poll every 20 ms for up to 0.8 s.
  Unchanged -> `nothingSelected`. Never read the content.
- `putOnPasteboard`: `clearContents()`, then write one `NSPasteboardItem` with `.string` and
  `PasteboardMarkers.internalWrite` (empty string value).
- `paste`: `putOnPasteboard`, wait 50 ms, send Cmd+V, wait 150 ms before returning.
- Calls must not overlap: queue them.

Acceptance: paste lands in TextEdit, a browser and Teams, from a voice command and from the ClipVoice window; the text
does not appear as a new history entry; "copy" with nothing selected reports `nothingSelected`; works with the
hold key still down.

## T4 Commands - `Sources/ClipVoiceCore/Commands`

Files: `CommandParser.swift`, `NumberWords.swift`; tests.

```swift
public struct CommandParser: Sendable {
    public init()
    public func parse(_ text: String) -> VoiceCommand?
    public func parse(_ utterance: Utterance) -> VoiceCommand?   // text, then alternatives in order; first match
    /// Phrases that bias the recognizer: every command phrase plus "paste/copy one" ... "twenty".
    public static let contextualPhrases: [String]
}
```

Behaviour
- Normalize: lowercase, punctuation (including `#`) to spaces, collapse spaces. Strip politeness only at the ends:
  leading "please", "okay", "ok", "hey"; trailing "please", "now".
- The whole remaining phrase must match:

| Command | Phrases |
|---|---|
| copySelection | copy; copy this/that/it; copy selection |
| copyItem(n) / pasteItem(n) | copy/paste [number/item/item number] N |
| pasteLatest | paste; paste this/that/it |
| showList / hideList | show/open [the/my] list/clipboard; hide/close [the/my] list/clipboard |
| screenshot | screenshot; screen shot; take [a] screenshot/screen shot |
| changeArea | change [the] area; change [the] screenshot area |
| takeIt | take it |
| cancel | cancel; cancel it/that |
| openScreenshots | open/show [the/my/last] screenshot(s) or screen shot(s) |

- Numbers 1...999: digits; words ("seven", "twenty one", "one hundred [and] five"); ordinals ("seventh", "7th").
  Homophones only in number position: won=1; to/too=2; for/fore=4; ate=8; tree/free=3; sex/sicks=6; tin/ten=10.
  0 or above 999 -> nil. "paste" followed by anything that is not a number -> nil.
- Likely mishearings accepted as whole phrases or as the first word before a number: copy = "coffee", "copie", "copied";
  paste = "paced", "pased", "haste", "pasted", "pace"; "change aria/the aria"; "take that" is NOT takeIt.
  A mishearing alone, without a number, is accepted only for "copied", "pasted", "paced", "pased".

Acceptance: table-driven tests for every phrase, 1...30 as digits and words, homophones, punctuation ("Paste 7."),
alternatives fallback, and negatives ("copy that file over there", "I took a screenshot", "", "paste zero").

## T5 Speech - `Sources/ClipVoice/Speech`

Files: `VoiceListener.swift`, `SpeechEngine.swift`, `HoldKeyMonitor.swift`.

```swift
@MainActor final class VoiceListener: VoiceListening {
    init(settings: AppSettings, contextualPhrases: [String])
}
```

Behaviour
- `start()`: check permissions (microphone, speech; accessibility in hold mode) without prompting; missing ->
  `.failed("Allow <title> in System Settings.")`. Then prepare the model, then `.ready` (hold) or `.listening` (always).
- While started, observe `settings.$listeningMode` and `$holdKey` and switch over live.
- Recognizer: `DictationTranscriber(locale:contentHints:transcriptionOptions:reportingOptions:attributeOptions:)` with
  locale `DictationTranscriber.supportedLocale(equivalentTo: Locale(identifier: "en_US"))`, `[.shortForm]`, `[]`,
  `[.volatileResults, .alternativeTranscriptions, .frequentFinalization]`, `[]`. It supports contextual strings:
  `let c = AnalysisContext(); c.contextualStrings[.general] = phrases; try await analyzer.setContext(c)`.
- Model: `AssetInventory.assetInstallationRequest(supporting: [transcriber])`; if non-nil report
  `.preparing("Downloading speech model…")` and `try await request.downloadAndInstall()`. Only this download uses the network.
- `SpeechAnalyzer(modules:options:)` with `.init(priority: .userInitiated, modelRetention: .processLifetime)`; `prepareToAnalyze(in:)`.
- Audio: `AVAudioEngine.inputNode.installTap`, convert EVERY buffer with `AVAudioConverter` to
  `SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith:)` (a wrong format gives silence, not an error), yield
  `AnalyzerInput(buffer:)` into an `AsyncStream`. The tap runs on an audio thread: capture only the converter, format and
  continuation, and build the closure in a nonisolated function. Rebuild on `.AVAudioEngineConfigurationChange`.
- **Hold mode:** `HoldKeyMonitor` uses BOTH `NSEvent.addGlobalMonitorForEvents` and `addLocalMonitorForEvents` for
  `.flagsChanged`; down = `event.keyCode == holdKey.keyCode && modifierFlags.rawValue & holdKey.flagMask != 0`.
  Key down -> microphone on, `.listening`. Key up -> keep recording 0.25 s, stop, end the stream,
  `finalizeAndFinishThroughEndOfInput()`, join final results, emit ONE utterance, `.ready`. If finals take over 2 s use the
  latest volatile text. Emit nothing for an empty phrase, or if another key or mouse button was pressed during the hold
  (the user was typing a shortcut or special character). Prepare the next analyzer early so the first word is not lost.
- **Always mode:** join finals and the latest volatile text, and emit ONE utterance after 0.8 s without a new final or
  changed text (never on a final alone: "paste seven" may arrive as "paste", "seven"). Remember the emitted
  audio end (`result.range.end`) and drop later results whose range starts before it, so one phrase never fires twice.
  Restart the analyzer after an error, waiting 1 s, 2 s, 4 s ... up to 30 s.
- `stop()` releases the microphone, so the orange indicator goes off. Late results after `stop()` are dropped.
- Audio and text are never saved or logged.

Acceptance: "paste seven" gives one utterance per phrase in both modes; microphone indicator is on only while held in
hold mode; Right Option + a letter fires nothing; switching AirPods on/off recovers; works offline after the download.

## T6 UI - `Sources/ClipVoice/UI`

Files: `MainWindowController.swift`, `MainView.swift`, `StatusItemController.swift`, `ListPanelController.swift`, `HUDController.swift`.

```swift
@MainActor final class MainWindowController {
    init(history: HistoryModel, state: AppState, settings: AppSettings, actions: AppActions)
    func show()                                  // creates once, then NSApp.activate() and front
}
@MainActor final class StatusItemController {
    init(state: AppState, settings: AppSettings, actions: AppActions)   // installs the item
}
@MainActor final class ListPanelController: ListPanelPresenting {
    init(history: HistoryModel, settings: AppSettings, actions: AppActions)
}
@MainActor final class HUDController: HUDPresenting { init() }
```

Behaviour
- **Main window** (about 520x640, resizable, frame autosaved): header with a listening on/off switch
  (`settings.listeningEnabled` -> `actions.setListeningEnabled`), status text and last heard phrase; Setup section with
  missing permissions; searchable numbered history. Search keeps each item's real number. Row: number, two-line preview,
  source app, time; actions Paste, Copy, Delete. Clear All asks first. Toolbar: Settings, Open Screenshots.
  Empty state explains how to start, using the current mode and `holdKey.title`.
- **Menu bar:** SF Symbol by status: off `mic.slash`, preparing `hourglass`, ready `mic`, listening `mic.fill` tinted red,
  failed `exclamationmark.triangle`. Menu: status line, Listening toggle, Show List, Take Screenshot, Change Area,
  Open Screenshots, Open ClipVoice, Settings…, Quit.
- **List panel:** `OverlayPanel(allowsKey: false)`, right side of `Displays.active`, about 360 wide, glass background, updates
  live, scrollable. Clicking a row calls `actions.pasteItem(id:)`. Close button. Never takes focus from the other app.
- **HUD:** glass capsule, bottom centre of `Displays.active`, ignores the mouse, hides after 1.5 s (3 s for errors).
- Glass: SwiftUI `.glassEffect(.regular, in: shape)`. Support light, dark and VoiceOver labels.

Acceptance: with TextEdit frontmost and typing, show/hide list does not move the insertion point or change the active
app; numbers match `HistoryModel`; status icon follows `AppState.listening`.

## T8 Packaging - `scripts/`, `Resources/`

Files: `Resources/Info.plist`, `Resources/AppIcon.icns` (or an iconset plus `iconutil` in the script), `scripts/build_app.sh`,
`scripts/install.sh`.

- `build_app.sh`: checks for macOS 26+ and a Swift 6.2+ toolchain with clear messages; `swift build -c release`; finds the binary with
  `swift build -c release --show-bin-path`; assembles `build/ClipVoice.app` (`Contents/MacOS/ClipVoice`, `Contents/Info.plist`,
  `Contents/Resources`); signs; prints the path. `set -euo pipefail`; paths with spaces work.
- `install.sh`: build, quit a running copy, copy to `/Applications`, start with `open` (starting the binary from Terminal
  gives the permissions to Terminal instead).
- **Signing:** identity from `$CODESIGN_IDENTITY`, else the first "Apple Development" identity, else a certificate named
  "ClipVoice Dev", else ad-hoc with a warning. Ad-hoc signing makes macOS forget all permissions after every rebuild, so the
  script prints how to create the "ClipVoice Dev" self-signed code-signing certificate in Keychain Access. No hardened runtime,
  no sandbox, no entitlements.
- `Info.plist`: `CFBundleIdentifier` com.clipvoice.app, `CFBundleExecutable` ClipVoice, `CFBundleName`, `CFBundlePackageType` APPL,
  `CFBundleShortVersionString` 1.0, `CFBundleVersion` 1, `CFBundleIconFile`, `LSMinimumSystemVersion` 26.0, `LSUIElement` true,
  `NSHighResolutionCapable` true, `NSMicrophoneUsageDescription`, `NSSpeechRecognitionUsageDescription`.

Acceptance: `bash -n` passes; plist parses (`python3 -c "import plistlib..."`); on a Mac one command gives a working app.

## T10 Area - `Sources/ClipVoice/Area`

Files: `AreaSelector.swift`, `AreaOverlayView.swift`, `AreaEditModel.swift`.

```swift
@MainActor final class AreaSelector: AreaSelecting { init() }
```

Behaviour
- `select`: one `OverlayPanel(frame: screen.frame, allowsKey: true, level: .screenSaver)` per `NSScreen`, dimmed outside the
  box. Key panel = the one with the box, else the one under the mouse.
- `initial` nil or not `Displays.usable`: crosshair, hint "Drag to draw the screenshot area"; dragging draws on the screen where the drag began.
- With a box: 8 handles resize, dragging inside moves, dragging outside draws a new one (also on another screen; only one box
  exists). Stay inside the display; minimum `AreaGeometry.minimumSide`. Show the size in points, "Take it" and "Cancel" buttons
  near the box and always on screen, and the hint: Say "take it" or press Return.
- Return = `confirm()`, Esc = `cancel()`, plus the two buttons. Result rect comes from `AreaGeometry.localRect` then `clamped`.
- Order all panels out and resume the continuation exactly once. If displays change
  (`NSApplication.didChangeScreenParametersNotification`), cancel.
- `flash`: mouse-ignoring, non-key panel, 3 pt accent outline drawn OUTSIDE the rect where there is room.
  A new flash replaces the current one. Return at once if the display is gone.
- Does not save the area and does not capture; T7 does.

Acceptance: correct rect on a primary and a secondary display with different scales and any arrangement; the other app
stays active; second `select` while selecting returns `.cancelled` without disturbing the first.

## T11 Capture - `Sources/ClipVoice/Capture`

Files: `ScreenshotService.swift`, `ScreenshotIndex.swift`, `ImageWriter.swift`.

```swift
@MainActor final class ScreenshotService: ScreenshotServicing {
    init(settings: AppSettings, indexURL: URL = AppPaths.screenshotIndexFile)   // calls reload()
}
```

Behaviour
- `CGPreflightScreenCaptureAccess()` false -> `screenRecordingDenied`. `Displays.usable(area)` nil -> `displayUnavailable`.
- `SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)`; match `SCDisplay.displayID` with
  `Displays.displayID(of:)`; `SCContentFilter(display:excludingApplications:exceptingWindows:)` excluding the application whose
  `processID` is ours, with `[]`. `config.sourceRect = area.rect`; `width/height = Int((side * CGFloat(filter.pointPixelScale)).rounded())`;
  `showsCursor = false`; `captureResolution = .best`; `SCScreenshotManager.captureImage(contentFilter:configuration:)`.
- Encode with `CGImageDestination` off the main thread: `UTType.png`, or `UTType.jpeg` quality 0.9; set DPI = 72 x scale.
- Name `ClipVoice yyyy-MM-dd at HH.mm.ss.<ext>` (`en_US_POSIX`); if taken add " 2", " 3" ... Never overwrite. Create the folder if missing.
- Index: JSON `[ScreenshotItem]`, newest first, atomic. It keeps files from earlier save folders. Missing files are dropped from the
  list by `reload()`. Never delete image files.

Acceptance: pixel-exact on Retina and non-Retina; no ClipVoice window in the image even while the outline is visible;
two captures within one second give two files; an unwritable folder gives `saveFailed`.

## T12 Strip - `Sources/ClipVoice/Strip`

Files: `ScreenshotStripController.swift`, `StripView.swift`, `StripThumbnailView.swift`.

```swift
@MainActor final class ScreenshotStripController: ScreenshotStripPresenting {
    init(settings: AppSettings, model: ScreenshotsModel)
}
```

Behaviour
- `OverlayPanel(allowsKey: false)`, centred at the top of `Displays.active.visibleFrame` with an 8 pt gap, about 150 high, as wide as its
  content up to the screen width minus 80, then scrolls sideways. `NSGlassEffectView` (`contentView`, `cornerRadius` 22) background.
- Shows `model.items.prefix(settings.screenshotCount)`, newest on the left, live. Empty: "No screenshots yet. Say “screenshot”."
- Thumbnails via `CGImageSourceCreateThumbnailAtIndex` off the main thread, cached by item id; time below.
- **Drag:** `StripThumbnailView` is an AppKit `NSView` + `NSDraggingSource`: start after 4 pt of movement,
  `NSDraggingItem(pasteboardWriter: item.fileURL as NSURL)`, thumbnail as the drag image, operation `.copy` in every context, so the
  original file stays. No other pasteboard types: Teams, Mail and Finder all take the file. The strip stays open after a drop.
- Double-click opens the file (`NSWorkspace.shared.open`). Right-click: Open, Show in Finder. Close button. No automatic hiding.
  If a file is gone when dragged, do nothing.

Acceptance: drag into Finder, Mail, desktop Teams and Teams in a browser attaches the image; the strip never takes focus;
a new screenshot appears at the left while open.

## T13 Settings - `Sources/ClipVoice/Settings`

Files: `SettingsWindowController.swift`, `SettingsView.swift`, `LoginItem.swift`.

```swift
@MainActor final class SettingsWindowController {
    init(settings: AppSettings, state: AppState, actions: AppActions)
    func show()
}
```

Behaviour: grouped SwiftUI `Form`; changes apply at once by binding to `AppSettings`.
- Listening: mode picker; hold key picker (`HoldKey.allCases`, disabled in always mode); note that Right Option also types special characters on some layouts.
- Clipboard: maximum items, stepper + field limited to `historyLimitRange`; Clear History (asks first, `actions.clearHistory()`).
  Note: history is stored unencrypted on this Mac.
- Screenshots: number shown (`screenshotCountRange`); folder with Choose… (`NSOpenPanel`, directories only, can create) and Show in Finder;
  format picker; saved area as "W x H on <screen name>" or "Not set"; Change Area (`actions.perform(.changeArea)`); Reset
  (`settings.screenshotArea = nil`).
- General: Open at login with `SMAppService.mainApp` `register()/unregister()`; read the real `status` whenever the window appears; on
  `.requiresApproval` offer `SMAppService.openSystemSettingsLoginItems()`; show errors inline.
- Permissions: every `PermissionKind` with state and a button calling `actions.requestPermission`.

Acceptance: every value survives a restart; out-of-range numbers cannot be stored; login toggle shows the real state.

## T7 App (integration, last) - `Sources/ClipVoice/App`

Files: `main.swift` (replace), `AppDelegate.swift`, `AppCoordinator.swift`.

`AppCoordinator: AppActions` creates everything, in this order:

```swift
settings = AppSettings(); state = AppState(); permissions = PermissionCenter()
history = HistoryStore(settings: settings); paste = PasteService(); parser = CommandParser()
voice = VoiceListener(settings: settings, contextualPhrases: CommandParser.contextualPhrases)
area = AreaSelector(); shots = ScreenshotService(settings: settings)
strip = ScreenshotStripController(settings: settings, model: shots.model); hud = HUDController()
// after init, because these need `self`:
main = MainWindowController(history: history.model, state: state, settings: settings, actions: self)
menu = StatusItemController(state: state, settings: settings, actions: self)
list = ListPanelController(history: history.model, actions: self)
prefs = SettingsWindowController(settings: settings, state: state, actions: self)
```

- Main menu with Edit (Cut/Copy/Paste/Select All) and Close, so shortcuts work in our text fields.
- Launch: `history.start()`; `voice.start()` if `listeningEnabled`; show the main window if a permission is missing or on
  `applicationShouldHandleReopen`. Quit: `voice.stop()`, `history.stop()`.
- Voice closures write `AppState`. When microphone, speech or accessibility becomes granted and listening is enabled, call `voice.start()`.
- Spoken phrase with no command: hold mode -> HUD `Didn't understand "…"`; always mode -> nothing.
- Run commands one at a time in arrival order, except `takeIt`, `cancel`, and `screenshot` during selection, which run at once
  (`select` is waiting inside the queue).

| Command | Steps |
|---|---|
| copySelection | `try await paste.copySelection()`; `history.captureNow(userInitiated: true)` |
| pasteLatest / pasteItem(n) / copyItem(n) | item or `historyEmpty` / `itemNotFound`; `paste.paste(text)` |
| showList / hideList | `list.show()` / `list.hide()` |
| screenshot | selecting: as takeIt. Else `Displays.usable(settings.screenshotArea)`: nil -> as changeArea; otherwise start `area.flash(a, duration: 0.7)`, wait for it, then `shots.capture(a)` |
| changeArea | ignored if selecting. `area.select(initial: usable area)`; `.confirmed(a)` -> save to `settings.screenshotArea`, then `shots.capture(a)` |
| takeIt | `area.confirm()`; HUD "Draw an area first" on false; nothing if not selecting |
| cancel | first that applies: selecting -> `area.cancel()`; `strip.hide()`; `list.hide()` |
| openScreenshots | `shots.reload()`; `strip.show()` |

After a capture: HUD "Screenshot saved". Every thrown error: HUD with `localizedDescription`, `isError: true`.
