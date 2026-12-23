import AppKit
import ClipVoiceCore

/// One screenshot: drag it out as a file, double-click to open, right-click for more.
final class StripThumbnailView: NSView, NSDraggingSource {
    static let size = NSSize(width: 152, height: 122)

    let item: ScreenshotItem
    var thumbnail: NSImage? { didSet { needsDisplay = true } }
    var onCopyText: ((ScreenshotItem) -> Void)?
    var onEdit: ((ScreenshotItem) -> Void)?

    private static let dragThreshold: CGFloat = 4
    private static let labelHeight: CGFloat = 16

    private let timeLabel = NSTextField(labelWithString: "")
    private var isHovered = false {
        didSet { if isHovered != oldValue { needsDisplay = true } }
    }
    private var mouseDownEvent: NSEvent?
    /// Keeps the drag source alive if this tile leaves the strip while it is being dragged.
    private var dragSelfReference: StripThumbnailView?

    init(item: ScreenshotItem) {
        self.item = item
        super.init(frame: NSRect(origin: .zero, size: StripThumbnailView.size))

        timeLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        timeLabel.textColor = .secondaryLabelColor
        timeLabel.alignment = .center
        timeLabel.lineBreakMode = .byTruncatingTail
        timeLabel.frame = NSRect(x: 0, y: 0, width: Self.size.width, height: Self.labelHeight)
        timeLabel.setAccessibilityElement(false)
        addSubview(timeLabel)

        toolTip = item.fileURL.lastPathComponent
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityHelp("Drag into another app, or press to open.")
        refreshTime()

        addTrackingArea(NSTrackingArea(rect: .zero,
                                       options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// "3:42 PM" today, "Yesterday, 3:42 PM" or a short date before that.
    func refreshTime() {
        let isToday = Calendar.current.isDateInToday(item.date)
        let text = (isToday ? Self.timeFormatter : Self.dateFormatter).string(from: item.date)
        timeLabel.stringValue = text
        setAccessibilityLabel("\(item.editedFrom == nil ? "Screenshot" : "Edited screenshot"), \(text)")
    }

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter
    }()

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        formatter.doesRelativeDateFormatting = true
        return formatter
    }()

    // MARK: Drawing

    private var wellRect: NSRect {
        let bottom = Self.labelHeight + 4
        return NSRect(x: 0, y: bottom, width: bounds.width, height: max(0, bounds.height - bottom))
    }

    /// Where the image is drawn: aspect-fit inside the well, never enlarged.
    private func imageRect(for image: NSImage) -> NSRect {
        let area = wellRect.insetBy(dx: 5, dy: 5)
        guard image.size.width > 0, image.size.height > 0 else { return area }
        let scale = min(1, area.width / image.size.width, area.height / image.size.height)
        let width = max(1, image.size.width * scale)
        let height = max(1, image.size.height * scale)
        return NSRect(x: area.midX - width / 2, y: area.midY - height / 2, width: width, height: height)
    }

    override func draw(_ dirtyRect: NSRect) {
        let well = NSBezierPath(roundedRect: wellRect.insetBy(dx: 1, dy: 1), xRadius: 10, yRadius: 10)
        NSColor.labelColor.withAlphaComponent(isHovered ? 0.14 : 0.06).setFill()
        well.fill()
        if isHovered {
            NSColor.controlAccentColor.setStroke()
            well.lineWidth = 2
            well.stroke()
        }

        guard let thumbnail else {
            drawPlaceholder()
            return
        }
        let rect = imageRect(for: thumbnail)
        let clip = NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5)
        NSGraphicsContext.saveGraphicsState()
        clip.addClip()
        NSGraphicsContext.current?.imageInterpolation = .high
        thumbnail.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        NSColor.separatorColor.setStroke()
        clip.lineWidth = 0.5
        clip.stroke()
        if item.editedFrom != nil { drawEditedBadge(on: rect) }
    }

    /// A small pencil in the corner marks an edited copy.
    private func drawEditedBadge(on rect: NSRect) {
        let badge = NSRect(x: rect.maxX - 21, y: rect.minY + 3, width: 18, height: 18)
        NSColor.black.withAlphaComponent(0.65).setFill()
        NSBezierPath(ovalIn: badge).fill()
        let configuration = NSImage.SymbolConfiguration(pointSize: 10, weight: .bold)
            .applying(NSImage.SymbolConfiguration(paletteColors: [.white]))
        guard let pencil = NSImage(systemSymbolName: "pencil", accessibilityDescription: nil)?
            .withSymbolConfiguration(configuration) else { return }
        pencil.draw(in: NSRect(x: badge.midX - pencil.size.width / 2, y: badge.midY - pencil.size.height / 2,
                               width: pencil.size.width, height: pencil.size.height),
                    from: .zero, operation: .sourceOver, fraction: 1)
    }

    private func drawPlaceholder() {
        let configuration = NSImage.SymbolConfiguration(pointSize: 26, weight: .light)
            .applying(NSImage.SymbolConfiguration(paletteColors: [.tertiaryLabelColor]))
        guard let symbol = NSImage(systemSymbolName: "photo", accessibilityDescription: nil)?
            .withSymbolConfiguration(configuration) else { return }
        let rect = NSRect(x: wellRect.midX - symbol.size.width / 2, y: wellRect.midY - symbol.size.height / 2,
                          width: symbol.size.width, height: symbol.size.height)
        symbol.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
    }

    // MARK: Mouse

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    /// The time label must not swallow clicks.
    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) {
            NSMenu.popUpContextMenu(makeMenu(), with: event, for: self)
            return
        }
        mouseDownEvent = event
    }

    override func mouseDragged(with event: NSEvent) {
        guard let down = mouseDownEvent else { return }
        let distance = hypot(event.locationInWindow.x - down.locationInWindow.x,
                             event.locationInWindow.y - down.locationInWindow.y)
        guard distance >= Self.dragThreshold else { return }
        mouseDownEvent = nil
        guard fileExists else { return }
        startDrag(from: down)
    }

    override func mouseUp(with event: NSEvent) {
        let wasClick = mouseDownEvent != nil
        mouseDownEvent = nil
        if wasClick, event.clickCount == 2 { openFile() }
    }

    override func menu(for event: NSEvent) -> NSMenu? { makeMenu() }

    // MARK: Dragging

    private func startDrag(from event: NSEvent) {
        // Only the file itself: with extra image or text types, chat apps may pick the wrong one.
        let draggingItem = NSDraggingItem(pasteboardWriter: item.fileURL as NSURL)
        let image = thumbnail ?? NSWorkspace.shared.icon(forFile: item.fileURL.path)
        draggingItem.setDraggingFrame(imageRect(for: image), contents: image)

        dragSelfReference = self
        let session = beginDraggingSession(with: [draggingItem], event: event, source: self)
        session.animatesToStartingPositionsOnCancelOrFail = true
    }

    /// Copy only, so no target can move the original file away.
    func draggingSession(_ session: NSDraggingSession,
                         sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }

    /// Otherwise holding Command would ask for a move and the drop would be refused.
    func ignoreModifierKeys(for session: NSDraggingSession) -> Bool { true }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        // No mouseExited arrives during a drag.
        if let window {
            isHovered = visibleRect.contains(convert(window.convertPoint(fromScreen: screenPoint), from: nil))
        } else {
            isHovered = false
        }
        // Released on the next turn, after AppKit has finished with the source.
        DispatchQueue.main.async { self.dragSelfReference = nil }
    }

    // MARK: Actions

    private var fileExists: Bool { FileManager.default.fileExists(atPath: item.fileURL.path) }

    private func makeMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let entries: [(String, Selector)] = [
            ("Open", #selector(openFile)),
            ("Edit", #selector(editImage)),
            ("Copy Text", #selector(copyImageText)),
            ("Show in Finder", #selector(showInFinder)),
        ]
        for (title, action) in entries {
            let entry = NSMenuItem(title: title, action: action, keyEquivalent: "")
            entry.target = self
            entry.isEnabled = fileExists
            menu.addItem(entry)
        }
        return menu
    }

    @objc private func copyImageText() {
        guard fileExists else { return }
        onCopyText?(item)
    }

    @objc private func editImage() {
        guard fileExists else { return }
        onEdit?(item)
    }

    @objc private func openFile() {
        guard fileExists else { return }
        NSWorkspace.shared.open(item.fileURL)
    }

    @objc private func showInFinder() {
        guard fileExists else { return }
        NSWorkspace.shared.activateFileViewerSelecting([item.fileURL])
    }

    override func accessibilityPerformPress() -> Bool {
        guard fileExists else { return false }
        openFile()
        return true
    }
}
