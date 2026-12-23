import ClipVoiceCore
import Foundation

/// The JSON list of saved screenshots, newest first. All file access runs on one serial queue,
/// so a load always sees the saves requested before it.
struct ScreenshotIndex {
    private let fileURL: URL
    private let queue = DispatchQueue(label: "com.clipvoice.app.screenshot-index", qos: .utility)

    init(fileURL: URL) {
        self.fileURL = fileURL
    }

    /// Missing or corrupt -> [].
    func load() -> [ScreenshotItem] {
        queue.sync {
            guard let data = try? Data(contentsOf: fileURL),
                  let items = try? JSONDecoder().decode([ScreenshotItem].self, from: data) else { return [] }
            return items
        }
    }

    /// A failure is ignored: the image is already saved and the list stays in memory.
    func save(_ items: [ScreenshotItem]) {
        let url = fileURL
        queue.async {
            do {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                        withIntermediateDirectories: true)
                try JSONEncoder().encode(items).write(to: url, options: .atomic)
            } catch {
                NSLog("ClipVoice: could not save the screenshot index: %@", error.localizedDescription)
            }
        }
    }
}
