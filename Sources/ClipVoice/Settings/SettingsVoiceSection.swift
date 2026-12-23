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
        }
    }
}
