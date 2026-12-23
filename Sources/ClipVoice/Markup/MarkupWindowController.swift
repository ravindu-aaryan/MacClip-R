import AppKit
import ClipVoiceCore
import Combine
import SwiftUI

/// Its own type, so that `changeArea` can find open editors.
final class MarkupWindow: NSWindow {}

/// One editor window for one screenshot.
@MainActor
final class MarkupWindowController: NSObject, NSWindowDelegate {
    var onClose: (() -> Void)?

    private let item: ScreenshotItem
    private let shots: ScreenshotServicing
    private let document: MarkupDocument
    private let window: MarkupWindow
    private let scrollView = NSScrollView()
    private let dragView = MarkupDragView(frame: NSRect(x: 0, y: 0, width: 130, height: 44))

    /// What `savedFile` shows. At first that is the original without shapes.
    private var savedShapes: [MarkupShape] = []
    private var savedFile: URL
    private var saveTask: Task<URL, Error>?
    /// True until the user zooms; the screenshot then follows the window's size.
    private var fitsWindow = true
    private var subscriptions: Set<AnyCancellable> = []

    init(item: ScreenshotItem, image: MarkupImage, shots: ScreenshotServicing) {
        self.item = item
        self.shots = shots
        document = MarkupDocument(image: image)
        savedFile = item.fileURL

        let room = (Displays.active ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let width = min(max(CGFloat(image.width) / image.scale + 40, 760), room.width * 0.85)
        let height = min(max(CGFloat(image.height) / image.scale + 160, 440), room.height * 0.8)
        window = MarkupWindow(contentRect: NSRect(x: room.midX - width / 2, y: room.midY - height / 2,
                                                  width: width, height: height),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        super.init()

        let canvas = MarkupCanvasView(document: document)
        let clip = MarkupClipView()
        scrollView.contentView = clip
        scrollView.documentView = canvas
        scrollView.drawsBackground = true
        scrollView.backgroundColor = .underPageBackgroundColor
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.allowsMagnification = true
        scrollView.minMagnification = 0.02
        scrollView.maxMagnification = 16
        scrollView.postsFrameChangedNotifications = true

        dragView.currentFile = { [weak self] in self?.currentFile }
        dragView.prepareFile = { [weak self] in self?.startSaving() }

        window.title = "Edit " + item.fileURL.lastPathComponent
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.contentMinSize = NSSize(width: 700, height: 360)
        window.delegate = self
        let view = MarkupEditorView(document: document, canvas: scrollView, dragView: dragView,
                                    zoomToFit: { [weak self] in self?.zoomToFit() },
                                    zoomToActualSize: { [weak self] in self?.zoomToActualSize() },
                                    save: { [weak self] in self?.startSaving() })
        let host = NSHostingView(rootView: view)
        host.sizingOptions = []
        window.contentView = host
        window.initialFirstResponder = canvas

        // Use the delivered values: @Published fires before the property changes.
        document.$shapes
            .sink { [weak self] shapes in self?.shapesChanged(shapes) }
            .store(in: &subscriptions)
        NotificationCenter.default.publisher(for: NSView.frameDidChangeNotification, object: scrollView)
            .receive(on: DispatchQueue.main)     // after the scroll view has laid itself out
            .sink { [weak self] _ in
                guard let self, self.fitsWindow else { return }
                self.zoomToFit()
            }
            .store(in: &subscriptions)
        NotificationCenter.default.publisher(for: NSScrollView.willStartLiveMagnifyNotification, object: scrollView)
            .sink { [weak self] _ in self?.fitsWindow = false }
            .store(in: &subscriptions)
    }

    func show() {
        NSApp.activate()
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
    }

    // MARK: Zoom

    /// Never larger than its real size.
    private func zoomToFit() {
        fitsWindow = true
        let size = scrollView.frame.size
        let image = document.image
        guard size.width > 40, size.height > 40 else { return }
        scrollView.magnification = min((size.width - 24) / CGFloat(image.width),
                                       (size.height - 24) / CGFloat(image.height),
                                       1 / image.scale)
    }

    private func zoomToActualSize() {
        fitsWindow = false
        scrollView.magnification = 1 / document.image.scale
    }

    // MARK: Saving

    private var isEdited: Bool { document.shapes != savedShapes }

    /// The file with exactly the current shapes, if there is one.
    private var currentFile: URL? {
        guard !isEdited, FileManager.default.fileExists(atPath: savedFile.path) else { return nil }
        return savedFile
    }

    private func shapesChanged(_ shapes: [MarkupShape]) {
        window.isDocumentEdited = shapes != savedShapes
        document.message = ""
        if let small = document.image.render(shapes, maxSide: 320) {
            dragView.image = NSImage(cgImage: small, size: NSSize(width: small.width, height: small.height))
        }
    }

    private func startSaving(thenClose: Bool = false) {
        Task { @MainActor in
            do {
                let file = try await save()
                document.message = file == item.fileURL ? "No changes to save" : "Saved " + file.lastPathComponent
                if thenClose { window.close() }
            } catch {
                let alert = NSAlert()
                alert.alertStyle = .warning
                alert.messageText = "The screenshot was not saved."
                alert.informativeText = error.localizedDescription
                alert.beginSheetModal(for: window) { _ in }
            }
        }
    }

    /// Writes a new file only if there are changes since the last one.
    private func save() async throws -> URL {
        while let running = saveTask { _ = await running.result }
        if let file = currentFile { return file }

        let shapes = document.shapes
        let task = Task { @MainActor () throws -> URL in
            defer {
                saveTask = nil
                document.isSaving = false
            }
            guard let image = document.image.render(shapes) else {
                throw ClipVoiceError.saveFailed("The image could not be drawn.")
            }
            let saved = try await shots.saveEdited(image, scale: document.image.scale, of: item)
            savedShapes = shapes
            savedFile = saved.fileURL
            window.isDocumentEdited = isEdited
            return saved.fileURL
        }
        saveTask = task
        document.isSaving = true
        return try await task.value
    }

    // MARK: NSWindowDelegate

    /// Makes Undo and Redo in the main menu work.
    func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? { document.undoManager }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard isEdited else { return true }
        let alert = NSAlert()
        alert.messageText = "Save the changes to this screenshot?"
        alert.informativeText = "The changes are saved as a new file. The original stays as it is."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Don’t Save")
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        alert.beginSheetModal(for: window) { [weak self] response in
            guard let self else { return }
            switch response {
            case .alertFirstButtonReturn: self.startSaving(thenClose: true)
            case .alertSecondButtonReturn: self.window.close()
            default: break
            }
        }
        return false
    }

    func windowWillClose(_ notification: Notification) {
        // On the next turn, because this releases the controller and its window.
        DispatchQueue.main.async { self.onClose?() }
    }
}
