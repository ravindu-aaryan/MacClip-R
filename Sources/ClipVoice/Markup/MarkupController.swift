import AppKit
import ClipVoiceCore

/// Opens one markup window per screenshot.
@MainActor
final class MarkupController: MarkupEditing {
    private let shots: ScreenshotServicing
    private var editors: [UUID: MarkupWindowController] = [:]

    init(shots: ScreenshotServicing) {
        self.shots = shots
    }

    func edit(_ item: ScreenshotItem) {
        if let open = editors[item.id] {
            open.show()
            return
        }
        guard let image = MarkupImage(contentsOf: item.fileURL) else {
            NSApp.activate()
            let alert = NSAlert()
            alert.messageText = "The screenshot cannot be edited."
            alert.informativeText = ClipVoiceError.itemUnavailable.localizedDescription
            alert.runModal()
            return
        }
        let editor = MarkupWindowController(item: item, image: image, shots: shots)
        editor.onClose = { [weak self] in self?.editors[item.id] = nil }
        editors[item.id] = editor
        editor.show()
    }
}
