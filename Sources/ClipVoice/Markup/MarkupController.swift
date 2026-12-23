import AppKit
import ClipVoiceCore

/// The markup editor. Until U8 builds it, screenshots open in the default app.
@MainActor
final class MarkupController: MarkupEditing {
    private let shots: ScreenshotServicing

    init(shots: ScreenshotServicing) {
        self.shots = shots
    }

    func edit(_ item: ScreenshotItem) {
        NSWorkspace.shared.open(item.fileURL)
    }
}
