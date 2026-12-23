import AppKit

/// The "Drag me" thumbnail. Drags the saved file, and asks for it to be saved first if needed.
final class MarkupDragView: NSView, NSDraggingSource {
    /// The file that holds exactly what is on the canvas, or nil if it still has to be saved.
    var currentFile: (() -> URL?)?
    /// Starts saving. The drag begins with the first mouse movement after the file exists.
    var prepareFile: (() -> Void)?
    var image: NSImage? { didSet { needsDisplay = true } }

    private static let dragThreshold: CGFloat = 4
    private var pressedAt: NSPoint?
    private var hasAskedForFile = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        toolTip = "Drag the edited screenshot into another app"
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Drag me")
        setAccessibilityHelp("Drag the edited screenshot into another app.")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }

    private var imageRect: NSRect {
        let area = NSRect(x: 6, y: 4, width: 56, height: max(1, bounds.height - 8))
        guard let size = image?.size, size.width > 0, size.height > 0 else { return area }
        let scale = min(area.width / size.width, area.height / size.height)
        let width = max(1, size.width * scale), height = max(1, size.height * scale)
        return NSRect(x: area.midX - width / 2, y: area.midY - height / 2, width: width, height: height)
    }

    override func draw(_ dirtyRect: NSRect) {
        let frame = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 8, yRadius: 8)
        NSColor.labelColor.withAlphaComponent(0.07).setFill()
        frame.fill()
        NSColor.separatorColor.setStroke()
        frame.stroke()
        NSGraphicsContext.current?.imageInterpolation = .high
        image?.draw(in: imageRect, from: .zero, operation: .sourceOver, fraction: 1)

        let text = NSAttributedString(string: "Drag me", attributes: [
            .font: NSFont.systemFont(ofSize: 12, weight: .medium),
            .foregroundColor: NSColor.labelColor,
        ])
        text.draw(at: NSPoint(x: 70, y: (bounds.height - text.size().height) / 2))
    }

    // MARK: Mouse

    override func mouseDown(with event: NSEvent) {
        pressedAt = event.locationInWindow
        hasAskedForFile = false
    }

    override func mouseUp(with event: NSEvent) { pressedAt = nil }

    override func mouseDragged(with event: NSEvent) {
        guard let pressedAt,
              hypot(event.locationInWindow.x - pressedAt.x,
                    event.locationInWindow.y - pressedAt.y) >= Self.dragThreshold else { return }
        guard let file = currentFile?() else {
            if !hasAskedForFile {
                hasAskedForFile = true
                prepareFile?()
            }
            return
        }
        self.pressedAt = nil

        // Only the file itself: with extra image or text types, chat apps may pick the wrong one.
        let item = NSDraggingItem(pasteboardWriter: file as NSURL)
        let pointer = convert(event.locationInWindow, from: nil)
        let size = imageRect.size
        item.setDraggingFrame(NSRect(x: pointer.x - size.width / 2, y: pointer.y - size.height / 2,
                                     width: size.width, height: size.height),
                              contents: image ?? NSWorkspace.shared.icon(forFile: file.path))
        let session = beginDraggingSession(with: [item], event: event, source: self)
        session.animatesToStartingPositionsOnCancelOrFail = true
    }

    // MARK: Dragging

    /// Copy only, so no target can move the file away.
    func draggingSession(_ session: NSDraggingSession,
                         sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }

    func ignoreModifierKeys(for session: NSDraggingSession) -> Bool { true }
}
