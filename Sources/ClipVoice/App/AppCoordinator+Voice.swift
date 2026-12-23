import ClipVoiceCore
import Foundation

/// Listening, pausing and turning phrases into commands (U3).
extension AppCoordinator {
    func setListeningEnabled(_ enabled: Bool) {
        settings.listeningEnabled = enabled
        isListeningPaused = false
        wakeWordHeardAt = nil
        if enabled { voice.start() } else { voice.stop() }
    }

    /// The microphone stays on in always mode, so that "resume listening" can be heard.
    func setListeningPaused(_ paused: Bool) {
        guard settings.listeningEnabled, paused != isListeningPaused else { return }
        isListeningPaused = paused
        wakeWordHeardAt = nil
        showPartial("")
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

    /// Nothing said while paused is shown.
    func showPartial(_ text: String) {
        // The command after "clip" must START in time; speaking it and the pause that ends it may take longer.
        if !text.isEmpty, state.partialText.isEmpty, isWakeWordFresh { wakeWordHeardAt = Date() }
        let shown = isListeningPaused ? "" : text
        if state.partialText != shown { state.partialText = shown }
    }

    func heard(_ utterance: Utterance) {
        let isPaused = isListeningPaused
        let needsWakeWord = settings.wakeWordEnabled && settings.listeningMode == .always
        let wakeWordHeard = needsWakeWord && isWakeWordFresh
        wakeWordHeardAt = nil
        if !isPaused { state.lastHeard = utterance.text }

        if needsWakeWord, !isPaused, parser.isWakeWordOnly(utterance.text) {
            wakeWordHeardAt = Date()
            hud.show("Yes?", isError: false)
            return
        }

        let context = CommandContext(mode: settings.listeningMode,
                                     wakeWordRequired: settings.wakeWordEnabled,
                                     wakeWordHeard: wakeWordHeard,
                                     isPaused: isPaused,
                                     areaNames: settings.namedAreas.map(\.name))
        if let command = parser.parse(utterance, context: context) {
            // Pausing and resuming have their own sounds.
            if command != .pauseListening, command != .resumeListening { sounds.play(.understood) }
            perform(command)
        } else if settings.listeningMode == .holdToTalk, !isPaused {
            hud.show("Didn't understand “\(utterance.text)”", isError: true)
            sounds.play(.failed)
        }
    }

    /// "clip" was said on its own less than 5 seconds ago.
    private var isWakeWordFresh: Bool {
        guard let heardAt = wakeWordHeardAt else { return false }
        return Date().timeIntervalSince(heardAt) <= 5
    }
}
