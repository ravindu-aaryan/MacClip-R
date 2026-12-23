import AppKit
import Combine

/// Shows the screenshot with its shapes and edits them with the mouse. One unit is one image pixel, y up;
/// the scroll view around it does the zooming.
final class MarkupCanvasView: NSView {
    private enum Gesture {
        case draw(MarkupShape)
        case move(MarkupShape, from: CGPoint)
        case resize(MarkupShape, handle: Int)
    }

    private static let handleSide: CGFloat = 9

    private let document: MarkupDocument
    private var gesture: Gesture?
    private var subscriptions: Set<AnyCancellable> = []

    init(document: MarkupDocument) {
        self.document = document
        super.init(frame: document.image.bounds)
        clipsToBounds = true
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Screenshot being edited")

        document.objectWillChange
            .sink { [weak self] _ in self?.needsDisplay = true }
            .store(in: &subscriptions)
        document.$tool
            .sink { [weak self] _ in
                guard let self else { return }
                self.window?.invalidateCursorRects(for: self)
            }
            .store(in: &subscriptions)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var acceptsFirstResponder: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func resetCursorRects() {
        addCursorRect(visibleRect, cursor: document.tool == .select ? .arrow : .crosshair)
    }

    /// Image pixels per point on screen at the current zoom.
    private var pixelsPerPoint: CGFloat {
        max(0.01, abs(convert(NSSize(width: 1, height: 1), from: nil).width))
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let unit = pixelsPerPoint
        context.saveGState()
        context.interpolationQuality = unit < 0.5 ? .none : .medium
        document.image.draw(document.visibleShapes, in: context)
        context.restoreGState()

        guard let id = document.selectedID,
              let shape = document.visibleShapes.first(where: { $0.id == id }) else { return }
        if shape.kind != .arrow {
            let outline = NSBezierPath(rect: shape.rect)
            outline.lineWidth = unit
            NSColor.controlAccentColor.setStroke()
            outline.stroke()
        }
        for point in shape.handles {
            let side = Self.handleSide * unit
            let handle = NSBezierPath(ovalIn: NSRect(x: point.x - side / 2, y: point.y - side / 2,
                                                     width: side, height: side))
            NSColor.white.setFill()
            handle.fill()
            NSColor.controlAccentColor.setStroke()
            handle.lineWidth = 1.5 * unit
            handle.stroke()
        }
    }

    // MARK: Mouse

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let raw = convert(event.locationInWindow, from: nil)
        let point = clamped(raw)
        if let kind = document.tool.kind {
            document.selectedID = nil
            gesture = .draw(document.newShape(kind, at: point))
            return
        }
        let reach = 8 * pixelsPerPoint
        if let selected = document.selected,
           let handle = selected.handles.firstIndex(where: { hypot($0.x - raw.x, $0.y - raw.y) <= reach }) {
            gesture = .resize(selected, handle: handle)
            return
        }
        let tolerance = 5 * pixelsPerPoint
        let topFirst = document.shapes.reversed()
        // The inside of a box counts only if nothing else is there.
        let hit = topFirst.first { $0.isHit(at: raw, tolerance: tolerance) }
            ?? topFirst.first { $0.kind == .box && $0.rect.contains(raw) }
        document.selectedID = hit?.id
        gesture = hit.map { .move($0, from: raw) }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let gesture else { return }
        let raw = convert(event.locationInWindow, from: nil)
        switch gesture {
        case .draw(var shape):
            shape.end = clamped(raw)
            document.draft = shape
        case .move(let shape, let from):
            document.draft = shape.moved(dx: raw.x - from.x, dy: raw.y - from.y, within: document.image.bounds)
        case .resize(let shape, let handle):
            document.draft = shape.movingHandle(handle, to: clamped(raw))
        }
        autoscroll(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        guard gesture != nil else { return }
        gesture = nil
        guard let draft = document.draft else { return }
        // Ignore a click that moved by accident, and boxes without an area.
        let minimum = 3 * pixelsPerPoint
        let isLargeEnough = draft.kind == .arrow
            ? draft.length >= minimum
            : draft.rect.width >= minimum && draft.rect.height >= minimum
        guard isLargeEnough else {
            document.draft = nil
            return
        }
        document.commitDraft()
        document.selectedID = draft.id
    }

    private func clamped(_ point: CGPoint) -> CGPoint {
        let bounds = document.image.bounds
        return CGPoint(x: min(max(point.x, bounds.minX), bounds.maxX),
                       y: min(max(point.y, bounds.minY), bounds.maxY))
    }

    // MARK: Keyboard

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 51, 117:     // Delete, Forward Delete
            gesture = nil
            document.deleteSelection()
        case 53:          // Esc
            gesture = nil
            document.draft = nil
            document.selectedID = nil
        default:
            super.keyDown(with: event)
        }
    }
}

/// Keeps the image in the middle when it is smaller than the window.
final class MarkupClipView: NSClipView {
    override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
        var rect = super.constrainBoundsRect(proposedBounds)
        guard let content = documentView?.frame else { return rect }
        if rect.width > content.width { rect.origin.x = content.midX - rect.width / 2 }
        if rect.height > content.height { rect.origin.y = content.midY - rect.height / 2 }
        return rect
    }
}
