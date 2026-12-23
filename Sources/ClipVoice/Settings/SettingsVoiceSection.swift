import ClipVoiceCore
import SwiftUI

struct SettingsVoiceSection: View {
    @ObservedObject var settings: AppSettings

    var body: some View {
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

            Toggle("Require the word “clip”", isOn: $settings.wakeWordEnabled)
                .disabled(settings.listeningMode == .holdToTalk)
            SettingsNote("Say “clip” first, for example “clip, paste 7”. Only used when always listening.")

            LabeledContent("Pause that ends a command") {
                HStack(spacing: 8) {
                    Slider(value: $settings.phrasePause, in: AppSettings.phrasePauseRange, step: 0.1) {
                        Text("Pause that ends a command")
                    }
                    .labelsHidden()
                    .accessibilityValue("\(pauseText) seconds")
                    Text("\(pauseText) s")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
            }
            .disabled(settings.listeningMode == .holdToTalk)

            Toggle("Play sounds for commands", isOn: $settings.soundCuesEnabled)
        }
    }

    private var pauseText: String {
        settings.phrasePause.formatted(.number.precision(.fractionLength(1)))
    }
}
