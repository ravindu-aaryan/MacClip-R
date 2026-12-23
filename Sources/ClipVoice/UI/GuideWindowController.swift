import AppKit
import ClipVoiceCore
import Combine
import SwiftUI

/// The first-run guide. Closing it, in any way, marks it as seen.
@MainActor
final class GuideWindowController: NSObject, NSWindowDelegate {
    private let history: HistoryModel
    private let state: AppState
    private let settings: AppSettings
    private let actions: AppActions
    private let model = GuideModel()
    private var window: NSWindow?
    private var stepObserver: AnyCancellable?

    init(history: HistoryModel, state: AppState, settings: AppSettings, actions: AppActions) {
        self.history = history
        self.state = state
        self.settings = settings
        self.actions = actions
        super.init()
    }

    var isVisible: Bool { window?.isVisible ?? false }

    func show() {
        let window = self.window ?? makeWindow()
        self.window = window
        NSApplication.shared.activate()
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        // Activation is only a request; make sure the window is visible even if macOS declines it.
        window.orderFrontRegardless()
    }

    /// Does not count as closing; the step is kept.
    func hide() { window?.orderOut(nil) }

    /// After `hide`. Does not take the user away from another app.
    func unhide() {
        window?.orderFrontRegardless()
        if NSApplication.shared.isActive { window?.makeKey() }
    }

    private func makeWindow() -> NSWindow {
        let size = NSSize(width: 560, height: 600)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable, .miniaturizable],
                              backing: .buffered, defer: false)
        window.title = "ClipVoice Guide"
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.collectionBehavior = [.moveToActiveSpace]
        window.delegate = self

        let host = NSHostingView(rootView: GuideView(model: model, history: history, state: state,
                                                     settings: settings, actions: actions,
                                                     finish: { [weak self] in self?.window?.close() }))
        host.sizingOptions = []
        window.contentView = host
        window.setContentSize(size)
        window.center()

        // The user tries the commands in another app, and has to see the instructions meanwhile.
        stepObserver = model.$step.sink { [weak window] step in
            window?.level = step == .tryIt ? .floating : .normal
        }
        return window
    }

    // MARK: NSWindowDelegate

    func windowWillClose(_ notification: Notification) {
        settings.hasSeenGuide = true
        model.step = .welcome     // where "Show Guide" starts
    }
}

private enum GuideStep: Int, CaseIterable {
    case welcome, permissions, voice, tryIt, screenshots

    var title: String {
        switch self {
        case .welcome: return "Welcome to ClipVoice"
        case .permissions: return "Allow what you need"
        case .voice: return "Choose how to talk"
        case .tryIt: return "Try it"
        case .screenshots: return "Screenshots"
        }
    }
}

@MainActor
private final class GuideModel: ObservableObject {
    @Published var step = GuideStep.welcome
}

private struct GuideView: View {
    @ObservedObject var model: GuideModel
    let history: HistoryModel
    let state: AppState
    let settings: AppSettings
    let actions: AppActions
    let finish: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(model: GuideModel, history: HistoryModel, state: AppState, settings: AppSettings,
         actions: AppActions, finish: @escaping () -> Void) {
        self.model = model
        self.history = history
        self.state = state
        self.settings = settings
        self.actions = actions
        self.finish = finish
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    GuideTitle(text: model.step.title)
                    content
                }
                .padding(.horizontal, 36)
                .padding(.vertical, 28)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            // A new view for each step, so it starts at the top and VoiceOver goes to its title.
            .id(model.step)
            .transition(.opacity)
            Divider()
            footer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var content: some View {
        switch model.step {
        case .welcome: GuideWelcome()
        case .permissions: GuidePermissions(state: state, actions: actions)
        case .voice: GuideVoice(state: state, settings: settings, actions: actions)
        case .tryIt: GuideTryIt(history: history, state: state, settings: settings, actions: actions)
        case .screenshots: GuideScreenshots(state: state, settings: settings, actions: actions)
        }
    }

    private var footer: some View {
        let steps = GuideStep.allCases
        let index = model.step.rawValue
        return HStack {
            Button("Back") { go(to: index - 1) }
                .disabled(index == 0)
            Spacer()
            HStack(spacing: 7) {
                ForEach(steps, id: \.self) { step in
                    Circle()
                        .fill(step == model.step ? Color.accentColor : Color.primary.opacity(0.2))
                        .frame(width: 7, height: 7)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Step \(index + 1) of \(steps.count)")
            Spacer()
            Button(index == steps.count - 1 ? "Done" : "Continue") {
                if index == steps.count - 1 { finish() } else { go(to: index + 1) }
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
        }
        .controlSize(.large)
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    private func go(to index: Int) {
        guard let step = GuideStep(rawValue: index) else { return }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { model.step = step }
    }
}

private struct GuideTitle: View {
    let text: String
    @AccessibilityFocusState private var isFocused: Bool

    init(text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(.largeTitle.weight(.bold))
            .accessibilityAddTraits(.isHeader)
            .accessibilityFocused($isFocused)
            .onAppear { isFocused = true }
    }
}

// MARK: - Parts

private struct GuideText: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// A symbol, a phrase or title, and what it does.
private struct GuideLine: View {
    let symbol: String
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: symbol)
                .foregroundStyle(Color.accentColor)
                .frame(width: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.headline)
                Text(detail)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// What the listener is doing and what it heard, live.
private struct GuideListening: View {
    @ObservedObject var state: AppState
    @ObservedObject var settings: AppSettings
    let actions: AppActions

    private var heard: String {
        if !state.partialText.isEmpty { return "“\(state.partialText)”" }
        if !state.lastHeard.isEmpty { return "Heard: “\(state.lastHeard)”" }
        return "Nothing heard yet"
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: MainStatusText.symbol(state.listening))
                .font(.system(size: 18, weight: .medium))
                .frame(width: 30)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(MainStatusText.title(state.listening))
                    .font(.headline)
                Text(MainStatusText.detail(state.listening, mode: settings.listeningMode, holdKey: settings.holdKey))
                    .fixedSize(horizontal: false, vertical: true)
                Text(heard)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 8)
            if !settings.listeningEnabled {
                Button("Turn On") { actions.setListeningEnabled(true) }
                    .accessibilityLabel("Turn on listening")
            }
        }
        .padding(14)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

// MARK: - Steps

private struct GuideWelcome: View {
    var body: some View {
        HStack(spacing: 18) {
            Image(nsImage: NSApplication.shared.applicationIconImage)
                .resizable()
                .frame(width: 88, height: 88)
                .accessibilityHidden(true)
            GuideText("ClipVoice remembers what you copy, and lets you copy, paste and take screenshots with your voice.")
        }
        GuideLine(symbol: "list.number", title: "Everything you copy gets a number",
                  detail: "1 is the newest. Say “paste 3” to paste the third one.")
        GuideLine(symbol: "menubar.arrow.up.rectangle", title: "It lives in the menu bar",
                  detail: "Look for the microphone at the top of the screen. This guide is in its menu too.")
        GuideLine(symbol: "lock", title: "It stays on this Mac",
                  detail: "The history is encrypted, and your speech is turned into text on this Mac.")
    }
}

private struct GuidePermissions: View {
    @ObservedObject var state: AppState
    let actions: AppActions

    private var allGranted: Bool {
        PermissionKind.allCases.allSatisfy { state.permissions[$0] == .granted }
    }

    var body: some View {
        GuideText("macOS asks you before an app may do these things. Allow them one by one; this page updates by itself.")
        VStack(alignment: .leading, spacing: 14) {
            ForEach(PermissionKind.allCases) { kind in
                MainPermissionRow(kind: kind, state: state.permissions[kind], actions: actions)
            }
        }
        if allGranted {
            Label("Everything is allowed", systemImage: "checkmark.circle.fill")
                .font(.headline)
                .foregroundStyle(.green)
        } else {
            GuideText("After you allow Screen Recording, macOS may ask to reopen ClipVoice. The guide then starts again. You can also skip a permission and allow it later in Settings.")
        }
    }
}

private struct GuideVoice: View {
    let state: AppState
    @ObservedObject var settings: AppSettings
    let actions: AppActions

    var body: some View {
        Picker("Listening", selection: $settings.listeningMode) {
            Text("Always listen. Just say a command.").tag(ListeningMode.always)
            Text("Listen only while I hold a key.").tag(ListeningMode.holdToTalk)
        }
        .pickerStyle(.radioGroup)
        .labelsHidden()
        .accessibilityLabel("Listening")

        if settings.listeningMode == .always {
            Toggle("Commands must start with the word “clip”", isOn: $settings.wakeWordEnabled)
            GuideText("Turn this on if you talk a lot near your Mac. Then say “clip, paste 3” instead of “paste 3”.")
        } else {
            Picker("Key to hold", selection: $settings.holdKey) {
                ForEach(HoldKey.allCases, id: \.self) { key in
                    Text(key.title).tag(key)
                }
            }
            .fixedSize()
            GuideText("Hold the key, say the command, then let go. The microphone is off the rest of the time.")
        }

        GuideListening(state: state, settings: settings, actions: actions)
        GuideText("You can change this at any time in Settings.")
    }
}

private struct GuideTryIt: View {
    @ObservedObject var history: HistoryModel
    let state: AppState
    @ObservedObject var settings: AppSettings
    let actions: AppActions

    /// The newest item when this step appeared.
    @State private var firstDate: Date?
    @State private var problem: String?

    init(history: HistoryModel, state: AppState, settings: AppSettings, actions: AppActions) {
        self.history = history
        self.state = state
        self.settings = settings
        self.actions = actions
        _firstDate = State(initialValue: history.items.first?.date)
    }

    private var copied: ClipItem? {
        guard let first = history.items.first, first.date != firstDate else { return nil }
        return first
    }

    private func say(_ command: String) -> String {
        if settings.listeningMode == .holdToTalk { return "hold \(settings.holdKey.title) and say “\(command)”" }
        return settings.wakeWordEnabled ? "say “clip, \(command)”" : "say “\(command)”"
    }

    var body: some View {
        GuideText("ClipVoice works in the app you are using. This window stays in front while you try it.")

        GuideLine(symbol: "1.circle", title: "Open some text",
                  detail: "Use any app, or open a practice note.")
        Button("Open Practice Note", action: openNote)
            .padding(.leading, 36)
        if let problem {
            Text(problem)
                .foregroundStyle(.red)
                .padding(.leading, 36)
        }
        GuideLine(symbol: "2.circle", title: "Copy",
                  detail: "Select a few words, then \(say("copy")).")
        if let copied {
            Label("Copied: " + copied.preview(maxLength: 60), systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .lineLimit(1)
                .padding(.leading, 36)
        }
        GuideLine(symbol: "3.circle", title: "Paste",
                  detail: "Click somewhere else in the text, then \(say("paste")).")
        GuideLine(symbol: "4.circle", title: "See the list",
                  detail: "To see everything with its number, \(say("show list")). Then \(say("paste 2")) or click an item.")

        GuideListening(state: state, settings: settings, actions: actions)
    }

    private func openNote() {
        problem = nil
        let note = FileManager.default.temporaryDirectory.appendingPathComponent("ClipVoice Practice.txt")
        let text = """
        Select these words and copy them with your voice.

        Then select this line and copy it too.

        Click below and paste:


        """
        do {
            // Kept if it is there, because it may be open with the user's text.
            if !FileManager.default.fileExists(atPath: note.path) {
                try text.write(to: note, atomically: true, encoding: .utf8)
            }
        } catch {
            problem = "The note could not be made. Please use any other app."
            return
        }
        if !NSWorkspace.shared.open(note) {
            problem = "The note could not be opened. Please use any other app."
        }
    }
}

private struct GuideScreenshots: View {
    @ObservedObject var state: AppState
    @ObservedObject var settings: AppSettings
    let actions: AppActions

    var body: some View {
        GuideText("Draw an area once, and ClipVoice takes a screenshot of it whenever you ask.")
        if let permission = state.permissions[.screenRecording], permission != .granted {
            MainPermissionRow(kind: .screenRecording, state: permission, actions: actions)
        }
        GuideLine(symbol: "camera.viewfinder", title: "“Screenshot”",
                  detail: "The first time, draw a box and say “take it”. After that it is taken at once.")
        GuideLine(symbol: "crop", title: "“Change area”", detail: "Moves or resizes the box.")
        GuideLine(symbol: "photo.on.rectangle.angled", title: "“Open screenshots”",
                  detail: "Shows the latest ones. Drag them into any app.")
        GuideLine(symbol: "pencil.tip.crop.circle", title: "“Edit screenshot”",
                  detail: "Adds arrows and boxes, or blurs what others should not see.")
        Button("Take a Screenshot") { actions.perform(.screenshot) }
            .disabled(state.permissions[.screenRecording] != .granted)
        GuideText("That is all. ClipVoice keeps running in the menu bar when you close this window.")
    }
}
