import AppKit
import ClipVoiceCore
import SwiftUI

struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var state: AppState
    @ObservedObject var loginItem: SettingsLoginItem
    let actions: AppActions
    let chooseFolder: () -> Void

    @State private var confirmingClear = false
    @State private var folderError: String?
    /// Bumped when displays change, so the saved area's screen name is looked up again.
    @State private var displayChanges = 0

    // Explicit, because private stored properties can make the generated initializer private.
    init(settings: AppSettings, state: AppState, loginItem: SettingsLoginItem, actions: AppActions,
         chooseFolder: @escaping () -> Void) {
        self.settings = settings
        self.state = state
        self.loginItem = loginItem
        self.actions = actions
        self.chooseFolder = chooseFolder
    }

    var body: some View {
        Form {
            listeningSection
            clipboardSection
            screenshotsSection
            generalSection
            permissionsSection
        }
        .formStyle(.grouped)
        .frame(minWidth: 480, minHeight: 400)
        .onReceive(NotificationCenter.default.publisher(
            for: NSApplication.didChangeScreenParametersNotification)) { _ in
            displayChanges += 1
        }
    }

    // MARK: Listening

    private var listeningSection: some View {
        Section("Listening") {
            Picker("Mode", selection: $settings.listeningMode) {
                ForEach(ListeningMode.allCases, id: \.self) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            Picker("Key to hold", selection: $settings.holdKey) {
                ForEach(HoldKey.allCases, id: \.self) { key in
                    Text(key.title).tag(key)
                }
            }
            .disabled(settings.listeningMode == .always)
            SettingsNote("Right Option also types special characters on some keyboard layouts. If you use it for that, choose another key.")
        }
    }

    // MARK: Clipboard

    private var clipboardSection: some View {
        Section("Clipboard") {
            SettingsNumberRow(title: "Maximum items", value: $settings.historyLimit,
                              range: AppSettings.historyLimitRange, step: 10)
            SettingsNote("Lowering this removes the oldest items. The history is stored unencrypted on this Mac.")
            LabeledContent("Clipboard box opacity") {
                Slider(value: $settings.clipboardOpacity, in: 0...1)
                    .frame(width: 180)
                    .accessibilityLabel("Clipboard box opacity")
            }
            Button("Clear History…", role: .destructive) { confirmingClear = true }
                .confirmationDialog("Clear the whole clipboard history?", isPresented: $confirmingClear) {
                    Button("Clear History", role: .destructive) { actions.clearHistory() }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("This cannot be undone. Screenshots are not affected.")
                }
        }
    }

    // MARK: Screenshots

    private var screenshotsSection: some View {
        Section("Screenshots") {
            SettingsNumberRow(title: "Number shown", value: $settings.screenshotCount,
                              range: AppSettings.screenshotCountRange, step: 1)
            Picker("Format", selection: $settings.imageFormat) {
                ForEach(ImageFormat.allCases, id: \.self) { format in
                    Text(format.title).tag(format)
                }
            }
            LabeledContent("Save to") {
                VStack(alignment: .trailing, spacing: 6) {
                    Text(folderText)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(settings.saveFolder.path)
                    HStack {
                        Button("Choose…") {
                            folderError = nil
                            chooseFolder()
                        }
                        Button("Show in Finder") { showFolder() }
                    }
                }
            }
            if let folderError {
                SettingsNote(folderError, isError: true)
            }
            LabeledContent("Saved area") {
                VStack(alignment: .trailing, spacing: 6) {
                    Text(areaText).id(displayChanges)
                    HStack {
                        Button("Change Area") { actions.perform(.changeArea) }
                        Button("Reset") { settings.screenshotArea = nil }
                            .disabled(settings.screenshotArea == nil)
                    }
                }
            }
            SettingsNote("Confirming a changed area also takes a screenshot.")
        }
    }

    private var folderText: String {
        (settings.saveFolder.path as NSString).abbreviatingWithTildeInPath
    }

    private var areaText: String {
        guard let area = settings.screenshotArea else { return "Not set" }
        let width = Int(area.rect.width.rounded())
        let height = Int(area.rect.height.rounded())
        let screen = Displays.screen(for: area)?.localizedName ?? "a screen that is not connected"
        return "\(width) x \(height) on \(screen)"
    }

    private func showFolder() {
        folderError = nil
        let folder = settings.saveFolder
        do {
            // The default folder does not exist until the first screenshot.
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            NSWorkspace.shared.activateFileViewerSelecting([folder])
        } catch {
            folderError = error.localizedDescription
        }
    }

    // MARK: General

    private var generalSection: some View {
        Section("General") {
            Toggle("Open at login", isOn: Binding(
                get: { loginItem.isOn },
                set: { loginItem.setEnabled($0) }
            ))
            if loginItem.needsApproval {
                HStack {
                    SettingsNote("macOS needs your approval in Login Items.")
                    Spacer()
                    Button("Open Login Items…") { loginItem.openSystemSettings() }
                }
            }
            if let error = loginItem.errorText {
                SettingsNote(error, isError: true)
            }
        }
    }

    // MARK: Permissions

    private var permissionsSection: some View {
        Section("Permissions") {
            ForEach(PermissionKind.allCases) { kind in
                SettingsPermissionRow(kind: kind, state: state.permissions[kind]) {
                    actions.requestPermission(kind)
                }
            }
        }
    }
}

private struct SettingsNote: View {
    let text: String
    let isError: Bool

    init(_ text: String, isError: Bool = false) {
        self.text = text
        self.isError = isError
    }

    var body: some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(isError ? Color.red : Color.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Number field plus stepper. Typing is a draft until Return or leaving the field: storing each keystroke
/// would shrink the history while the user is still typing "200". Only values inside `range` are stored.
private struct SettingsNumberRow: View {
    let title: String
    @Binding var value: Int
    let range: ClosedRange<Int>
    let step: Int

    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        LabeledContent {
            HStack(spacing: 6) {
                TextField(title, text: $draft)
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 70)
                    .focused($focused)
                    .onSubmit { commit() }
                Stepper(title, onIncrement: { change(by: step) }, onDecrement: { change(by: -step) })
                    .labelsHidden()
            }
        } label: {
            Text(title)
            Text("\(range.lowerBound) to \(range.upperBound)")
        }
        .onAppear { draft = String(value) }
        .onChange(of: value) { _, newValue in draft = String(newValue) }
        .onChange(of: focused) { _, isFocused in
            if !isFocused { commit() }
        }
    }

    private func commit() {
        let typed = draft.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "")
        if let number = Int(typed) { store(number) }
        draft = String(value)       // shows the limited value, or undoes text that is not a number
    }

    private func change(by amount: Int) {
        commit()
        store(value + amount)
        draft = String(value)
    }

    private func store(_ number: Int) {
        let limited = min(max(number, range.lowerBound), range.upperBound)
        if limited != value { value = limited }
    }
}

private struct SettingsPermissionRow: View {
    let kind: PermissionKind
    /// nil until the app's first check.
    let state: PermissionState?
    let request: () -> Void

    var body: some View {
        LabeledContent {
            HStack(spacing: 10) {
                Label(stateText, systemImage: symbol)
                    .foregroundStyle(color)
                // Asking again does nothing for some permissions that are already allowed.
                Button("Allow…", action: request)
                    .disabled(state == .granted)
                    .accessibilityLabel("Allow \(kind.title)")
            }
        } label: {
            Text(kind.title)
            Text(kind.reason)
        }
    }

    private var stateText: String {
        switch state {
        case .some(.granted): return "Allowed"
        case .some(.denied): return "Denied"
        case .some(.notDetermined): return "Not allowed yet"
        case .none: return "Checking…"
        }
    }

    private var symbol: String {
        switch state {
        case .some(.granted): return "checkmark.circle.fill"
        case .some(.denied): return "xmark.circle.fill"
        case .some(.notDetermined), .none: return "questionmark.circle"
        }
    }

    private var color: Color {
        switch state {
        case .some(.granted): return .green
        case .some(.denied): return .red
        case .some(.notDetermined), .none: return .secondary
        }
    }
}
