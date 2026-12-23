import ClipVoiceCore
import SwiftUI

/// Observes nothing itself, so live speech text does not re-run the history search.
struct MainView: View {
    let store: HistoryStore
    let state: AppState
    let settings: AppSettings
    let actions: AppActions

    var body: some View {
        VStack(spacing: 0) {
            MainHeaderView(state: state, settings: settings, actions: actions)
            MainLockedView(store: store)
            MainSetupView(state: state, actions: actions)
            Divider()
            MainHistoryView(history: store.model, settings: settings, actions: actions)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

// MARK: - Status text shared by the header and the menu bar

enum MainStatusText {
    static func title(_ status: ListeningStatus) -> String {
        switch status {
        case .off: return "Listening is off"
        case .preparing: return "Getting ready…"
        case .ready: return "Ready"
        case .listening: return "Listening…"
        case .paused: return "Paused"
        case .failed: return "Not listening"
        }
    }

    static func detail(_ status: ListeningStatus, mode: ListeningMode, holdKey: HoldKey) -> String {
        switch status {
        case .off:
            return "Turn it on to use voice commands."
        case .preparing(let message), .failed(let message):
            return message
        case .ready:
            return mode == .holdToTalk ? "Hold \(holdKey.title) and speak." : "Say a command."
        case .listening:
            return mode == .holdToTalk ? "Release the key when you are done." : "Say a command at any time."
        case .paused:
            return "Say “resume listening” to continue."
        }
    }

    static func symbol(_ status: ListeningStatus) -> String {
        switch status {
        case .off: return "mic.slash"
        case .preparing: return "hourglass"
        case .ready: return "mic"
        case .listening: return "mic.fill"
        case .paused: return "pause.circle"
        case .failed: return "exclamationmark.triangle"
        }
    }
}

// MARK: - Header

private struct MainHeaderView: View {
    @ObservedObject var state: AppState
    @ObservedObject var settings: AppSettings
    let actions: AppActions

    private var tint: Color {
        switch state.listening {
        case .off, .preparing, .paused: return .secondary
        case .ready: return .accentColor
        case .listening: return .red
        case .failed: return .orange
        }
    }

    private var phrase: String {
        if !state.partialText.isEmpty { return "“\(state.partialText)”" }
        if !state.lastHeard.isEmpty { return "Last heard: “\(state.lastHeard)”" }
        return "Last heard: nothing yet"
    }

    private var listeningBinding: Binding<Bool> {
        Binding(get: { settings.listeningEnabled },
                set: { actions.setListeningEnabled($0) })
    }

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: MainStatusText.symbol(state.listening))
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 46, height: 46)
                .background(tint.opacity(0.14), in: Circle())
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(MainStatusText.title(state.listening))
                    .font(.headline)
                Text(MainStatusText.detail(state.listening, mode: settings.listeningMode,
                                           holdKey: settings.holdKey))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Text(phrase)
                    .font(.callout)
                    .foregroundStyle(state.partialText.isEmpty ? Color.secondary : Color.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .accessibilityElement(children: .combine)

            Spacer(minLength: 8)

            Toggle("Listening", isOn: listeningBinding)
                .toggleStyle(.switch)
                .labelsHidden()
                .help(settings.listeningEnabled ? "Turn listening off" : "Turn listening on")
        }
        .padding(16)
    }
}

// MARK: - Locked history

/// The message can arrive long after launch, when the user answers a Keychain prompt.
private struct MainLockedView: View {
    @ObservedObject var store: HistoryStore

    var body: some View {
        if let message = store.lockedMessage {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: "lock.trianglebadge.exclamationmark")
                    .foregroundStyle(.red)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Your saved history is locked")
                        .font(.headline)
                    Text(message)
                        .font(.callout)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.red.opacity(0.10), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .padding(.horizontal, 16)
            .padding(.bottom, 14)
        }
    }
}

// MARK: - Setup

private struct MainSetupView: View {
    @ObservedObject var state: AppState
    let actions: AppActions

    private var missing: [PermissionKind] {
        PermissionKind.allCases.filter { kind in
            guard let value = state.permissions[kind] else { return false }
            return value != .granted
        }
    }

    var body: some View {
        if !missing.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("Setup")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                ForEach(missing) { kind in
                    MainPermissionRow(kind: kind, state: state.permissions[kind], actions: actions)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .padding(.horizontal, 16)
            .padding(.bottom, 14)
        }
    }

}

/// Also used by the guide.
struct MainPermissionRow: View {
    let kind: PermissionKind
    /// nil until the app's first check.
    let state: PermissionState?
    let actions: AppActions

    var body: some View {
        let denied = state == .denied
        let granted = state == .granted
        HStack(spacing: 10) {
            Image(systemName: symbol(kind))
                .frame(width: 22)
                .foregroundStyle(granted ? Color.secondary : Color.orange)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(kind.title)
                Text(reason(kind))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 8)
            if granted {
                Label("Allowed", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .accessibilityLabel("\(kind.title) is allowed")
            } else {
                Button(denied ? "Open Settings…" : "Allow…") {
                    actions.requestPermission(kind)
                }
                .accessibilityLabel(denied ? "Open Settings for \(kind.title)" : "Allow \(kind.title)")
            }
        }
    }

    private func reason(_ kind: PermissionKind) -> String {
        kind == .screenRecording ? kind.reason + " You may need to reopen ClipVoice afterwards." : kind.reason
    }

    private func symbol(_ kind: PermissionKind) -> String {
        switch kind {
        case .microphone: return "mic"
        case .speechRecognition: return "waveform"
        case .accessibility: return "accessibility"
        case .screenRecording: return "camera.viewfinder"
        case .clipboard: return "doc.on.clipboard"
        }
    }
}

// MARK: - History

private struct MainNumberedClip: Identifiable {
    let number: Int
    let item: ClipItem
    var id: UUID { item.id }
}

private struct MainHistoryView: View {
    @ObservedObject var history: HistoryModel
    @ObservedObject var settings: AppSettings
    let actions: AppActions

    @State private var query = ""
    @State private var confirmsClear = false
    @FocusState private var searchFocused: Bool

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var visiblePins: [PinnedClip] {
        history.pins.filter { HistorySearch.matches($0.item, query: trimmedQuery) }
    }

    /// Numbers are assigned before filtering, so a search result keeps the number to say aloud.
    private var visibleClips: [MainNumberedClip] {
        let all = history.items.enumerated().map { MainNumberedClip(number: $0.offset + 1, item: $0.element) }
        return all.filter { HistorySearch.matches($0.item, query: trimmedQuery) }
    }

    var body: some View {
        if history.items.isEmpty && history.pins.isEmpty {
            MainEmptyView(settings: settings, showGuide: { actions.showGuide() })
        } else {
            VStack(spacing: 0) {
                searchBar
                results(visiblePins, visibleClips)
            }
            .alert("Clear all items?", isPresented: $confirmsClear) {
                Button("Clear All", role: .destructive) {
                    query = ""
                    actions.clearHistory()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This removes everything in the list. Pinned items stay. You cannot undo this.")
            }
        }
    }

    private var searchBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Button {
                    searchFocused = true
                } label: {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .keyboardShortcut("f", modifiers: .command)
                .accessibilityLabel("Search")

                TextField("Search copied items", text: $query)
                    .textFieldStyle(.plain)
                    .focused($searchFocused)
                    .onExitCommand { query = "" }

                if !query.isEmpty {
                    Button {
                        query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Color.primary.opacity(0.06), in: Capsule())

            Button("Clear All…") { confirmsClear = true }
                .disabled(history.items.isEmpty)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private func results(_ pins: [PinnedClip], _ clips: [MainNumberedClip]) -> some View {
        if pins.isEmpty && clips.isEmpty {
            ContentUnavailableView.search(text: trimmedQuery)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List {
                if !pins.isEmpty {
                    Section("Pinned") {
                        ForEach(pins) { pin in
                            MainClipRow(label: "P\(pin.number)", spokenName: "pin \(pin.number)",
                                        id: pin.id, item: pin.item, pinNumber: pin.number, isPinRow: true,
                                        actions: actions)
                        }
                    }
                }
                if !clips.isEmpty {
                    Section(pins.isEmpty ? "" : "Recent") {
                        ForEach(clips) { clip in
                            MainClipRow(label: String(clip.number), spokenName: "item \(clip.number)",
                                        id: clip.item.id, item: clip.item,
                                        pinNumber: pinNumber(of: clip.item), isPinRow: false,
                                        actions: actions)
                        }
                    }
                }
            }
            .listStyle(.inset)
        }
    }

    private func pinNumber(of item: ClipItem) -> Int? {
        history.pins.first { HistoryList.isSameContent($0.item.content, item.content) }?.number
    }
}

private struct MainClipRow: View {
    let label: String
    let spokenName: String
    /// The entry's id, or the pin's in a pinned row.
    let id: UUID
    let item: ClipItem
    /// Set if this content is pinned.
    let pinNumber: Int?
    let isPinRow: Bool
    let actions: AppActions

    @State private var showsCopied = false

    init(label: String, spokenName: String, id: UUID, item: ClipItem, pinNumber: Int?, isPinRow: Bool,
         actions: AppActions) {
        self.label = label
        self.spokenName = spokenName
        self.id = id
        self.item = item
        self.pinNumber = pinNumber
        self.isPinRow = isPinRow
        self.actions = actions
    }

    var body: some View {
        HStack(spacing: 12) {
            Text(label)
                .font(.system(.title3, design: .rounded).weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(Color.accentColor)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(width: 36, alignment: .trailing)
                .accessibilityLabel(spokenName)

            VStack(alignment: .leading, spacing: 3) {
                ClipContentView(item: item, maxLength: 240)
                Text(ClipContentView.caption(item))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            HStack(spacing: 8) {
                Button("Paste") { paste() }
                    .buttonStyle(.bordered)
                    .help("Paste into the app you used last")
                    .accessibilityLabel("Paste \(spokenName)")

                Button(action: copy) {
                    Image(systemName: showsCopied ? "checkmark" : "doc.on.doc")
                        .frame(width: 18, height: 18)
                }
                .buttonStyle(.borderless)
                .help("Copy")
                .accessibilityLabel(showsCopied ? "Copied" : "Copy \(spokenName)")

                Button(action: togglePin) {
                    Image(systemName: pinNumber == nil ? "pin" : "pin.slash")
                        .frame(width: 18, height: 18)
                }
                .buttonStyle(.borderless)
                .help(pinNumber == nil ? "Pin" : "Unpin")
                .accessibilityLabel((pinNumber == nil ? "Pin " : "Unpin ") + spokenName)

                if !isPinRow {
                    Button { actions.deleteItem(id: id) } label: {
                        Image(systemName: "trash")
                            .frame(width: 18, height: 18)
                    }
                    .buttonStyle(.borderless)
                    .help("Delete")
                    .accessibilityLabel("Delete \(spokenName)")
                }
            }
        }
        .padding(.vertical, 5)
        .contextMenu {
            Button("Paste") { paste() }
            Button("Copy") { copy() }
            Button(pinNumber == nil ? "Pin" : "Unpin") { togglePin() }
            if !isPinRow {
                Divider()
                Button("Delete", role: .destructive) { actions.deleteItem(id: id) }
            }
        }
    }

    private func paste() {
        if isPinRow, let pinNumber {
            actions.perform(.pastePin(pinNumber))
        } else {
            actions.pasteItem(id: id)
        }
    }

    private func togglePin() {
        if let pinNumber {
            actions.perform(.unpin(pinNumber))
        } else {
            actions.pinItem(id: id)
        }
    }

    private func copy() {
        actions.copyItem(id: id)
        showsCopied = true
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.2))
            showsCopied = false
        }
    }
}

private struct MainEmptyView: View {
    @ObservedObject var settings: AppSettings
    let showGuide: () -> Void

    init(settings: AppSettings, showGuide: @escaping () -> Void) {
        self.settings = settings
        self.showGuide = showGuide
    }

    private var steps: [String] {
        var result: [String] = []
        if !settings.listeningEnabled {
            result.append("Turn on listening with the switch above.")
        }
        result.append("Select some text in any app.")
        if settings.listeningMode == .holdToTalk {
            result.append("Hold \(settings.holdKey.title), say “copy”, then release the key.")
            result.append("Click where you want the text, hold the key again and say “paste 1”.")
        } else {
            result.append("Say “copy”.")
            result.append("Click where you want the text and say “paste 1”.")
        }
        return result
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                Image(systemName: "list.clipboard")
                    .font(.system(size: 38))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text("Nothing copied yet")
                    .font(.title2.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)

                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text(String(index + 1) + ".")
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                            Text(step)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }

                Text("Text, images and files you copy with ⌘C appear here too. You can also say “show list”, “screenshot”, “change area” or “open screenshots”.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)

                Button("Show Guide", action: showGuide)
            }
            .frame(maxWidth: 380)
            .padding(24)
            .frame(maxWidth: .infinity)
        }
    }
}
