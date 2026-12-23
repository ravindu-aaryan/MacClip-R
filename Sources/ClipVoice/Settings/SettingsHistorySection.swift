import ClipVoiceCore
import SwiftUI

struct SettingsHistorySection: View {
    @ObservedObject var settings: AppSettings
    let actions: AppActions

    @State private var confirmingClear = false

    // Explicit, because private stored properties can make the generated initializer private.
    init(settings: AppSettings, actions: AppActions) {
        self.settings = settings
        self.actions = actions
    }

    var body: some View {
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
}
