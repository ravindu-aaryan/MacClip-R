import AppKit
import ClipVoiceCore

/// Plays short system sounds for voice commands. A new sound replaces one that is still playing.
@MainActor
final class SoundCuePlayer: SoundCuePlaying {
    private let settings: AppSettings
    private var current: NSSound?

    init(settings: AppSettings) {
        self.settings = settings
    }

    func play(_ cue: SoundCue) {
        guard settings.soundCuesEnabled else { return }
        current?.stop()
        current = NSSound(named: Self.soundName(cue))
        current?.volume = 0.4
        current?.play()
    }

    private static func soundName(_ cue: SoundCue) -> String {
        switch cue {
        case .understood: return "Tink"
        case .failed: return "Basso"
        case .paused: return "Submarine"
        case .resumed: return "Pop"
        }
    }
}
