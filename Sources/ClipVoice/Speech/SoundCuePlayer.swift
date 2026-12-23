import ClipVoiceCore

/// Plays short sounds for voice commands. U3 implements it.
@MainActor
final class SoundCuePlayer: SoundCuePlaying {
    private let settings: AppSettings

    init(settings: AppSettings) {
        self.settings = settings
    }

    func play(_ cue: SoundCue) {}
}
