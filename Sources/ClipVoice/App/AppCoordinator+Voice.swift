import ClipVoiceCore
import Foundation

/// Listening, pausing and turning phrases into commands (U3).
extension AppCoordinator {
    func setListeningEnabled(_ enabled: Bool) {
        settings.listeningEnabled = enabled
        isListeningPaused = false
        if enabled { voice.start() } else { voice.stop() }
    }

    /// The microphone stays on in always mode, so that "resume listening" can be heard.
    func setListeningPaused(_ paused: Bool) {
        guard settings.listeningEnabled, paused != isListeningPaused else { return }
        isListeningPaused = paused
        listenerStatusChanged(listenerStatus)
        hud.show(paused ? "Paused. Say “resume listening” to continue." : "Listening again", isError: false)
        sounds.play(paused ? .paused : .resumed)
    }

    func listenerStatusChanged(_ status: ListeningStatus) {
        listenerStatus = status
        switch status {
        case .ready, .listening: state.listening = isListeningPaused ? .paused : status
        case .off, .preparing, .failed, .paused: state.listening = status
        }
    }

    func showPartial(_ text: String) {
        if state.partialText != text { state.partialText = text }
    }

    func heard(_ utterance: Utterance) {
        state.lastHeard = utterance.text
        let context = CommandContext(mode: settings.listeningMode,
                                     wakeWordRequired: settings.wakeWordEnabled,
                                     isPaused: isListeningPaused,
                                     areaNames: settings.namedAreas.map(\.name))
        if let command = parser.parse(utterance, context: context) {
            perform(command)
        } else if settings.listeningMode == .holdToTalk, !isListeningPaused {
            hud.show("Didn't understand “\(utterance.text)”", isError: true)
        }
    }
}
