import ClipVoiceCore
import SwiftUI

struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var state: AppState
    @ObservedObject var loginItem: SettingsLoginItem
    let actions: AppActions
    let chooseFolder: () -> Void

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
            SettingsVoiceSection(settings: settings)
            SettingsHistorySection(settings: settings, actions: actions)
            SettingsScreenshotsSection(settings: settings, actions: actions, chooseFolder: chooseFolder)
            generalSection
            permissionsSection
        }
        .formStyle(.grouped)
        .frame(minWidth: 480, minHeight: 400)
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
