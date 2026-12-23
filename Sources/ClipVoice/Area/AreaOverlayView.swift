import AppKit
import ClipVoiceCore
import QuartzCore

/// Points are in AppKit global coordinates.
@MainActor
protocol AreaOverlayViewDelegate: AnyObject {
    func areaOverlay(_ view: AreaOverlayView, hitAt point: CGPoint) -> AreaEditModel.Hit
    func areaOverlay(_ view: AreaOverlayView, mouseDownAt point: CGPoint)
    func areaOverlay(_ view: AreaOverlayView, mouseDraggedTo point: CGPoint)
    func areaOverlayMouseUp(_ view: AreaOverlayView)
    func areaOverlayConfirm(_ view: AreaOverlayView)
    func areaOverlayCancel(_ view: AreaOverlayView)
}

/// Fills one screen: dimming, the box with its handles, and the button bar.
/// Not flipped, so view coordinates = global coordinates minus the screen's origin.
final class AreaOverlayView: NSView {
    let displayIndex: Int
    weak var delegate: AreaOverlayViewDelegate?

    private let screenFrame: CGRect
    private let topInset: CGFloat

    private let canvas = AreaPassthroughView()
    private let dimLayers = (0..<4).map { _ in CALayer() }
    private let boxLayer = CALayer()
    private let handleLayers = (0..<8).map { _ in CALayer() }

    private let sizeLabel = NSTextField(labelWithString: "")
    private let bar = AreaBarView()
    private let hint = AreaPassthroughView()
    private let hintLabel = NSTextField(labelWithString: "Drag to draw the screenshot area")
    private var takeButton: AreaButton?

    private static let lineWidth: CGFloat = 2
    private static let handleSize: CGFloat = 10

    /// `topInset` is the height hidden by a camera housing.
    init(displayIndex: Int, screenFrame: CGRect, topInset: CGFloat) {
        self.displayIndex = displayIndex
        self.screenFrame = screenFrame
        self.topInset = topInset
        super.init(frame: CGRect(origin: .zero, size: screenFrame.size))
        setUpCanvas()
        setUpBar()
        setUpHint()
        addTrackingArea(NSTrackingArea(
            rect: .zero,
            options: [.activeAlways, .inVisibleRect, .mouseMoved, .mouseEnteredAndExited, .cursorUpdate],
            owner: self, userInfo: nil))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    // MARK: Content

    /// - Parameters:
    ///   - box: global rect if the box is on this screen.
    ///   - canConfirm: whether the box is large enough.
    ///   - showsHint: true while no box exists on any screen.
    func update(box: CGRect?, canConfirm: Bool, showsHint: Bool) {
        let local = box?.offsetBy(dx: -screenFrame.minX, dy: -screenFrame.minY)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layOutCanvas(box: local)
        CATransaction.commit()

        hint.isHidden = !showsHint
        guard let local else {
            bar.isHidden = true
            return
        }
        sizeLabel.stringValue = "\(Int(local.width)) × \(Int(local.height))"
        takeButton?.isEnabled = canConfirm
        let size = bar.fittedSize
        bar.frame = CGRect(origin: barOrigin(size: size, box: local), size: size)
        bar.isHidden = false
    }

    private func layOutCanvas(box: CGRect?) {
        guard let box else {
            dimLayers[0].frame = bounds
            for layer in dimLayers.dropFirst() { layer.frame = .zero }
            boxLayer.isHidden = true
            for layer in handleLayers { layer.isHidden = true }
            return
        }
        let width = bounds.width
        dimLayers[0].frame = CGRect(x: 0, y: 0, width: width, height: max(0, box.minY))
        dimLayers[1].frame = CGRect(x: 0, y: box.maxY, width: width, height: max(0, bounds.height - box.maxY))
        dimLayers[2].frame = CGRect(x: 0, y: box.minY, width: max(0, box.minX), height: box.height)
        dimLayers[3].frame = CGRect(x: box.maxX, y: box.minY, width: max(0, width - box.maxX), height: box.height)

        boxLayer.isHidden = false
        boxLayer.frame = box.insetBy(dx: -Self.lineWidth, dy: -Self.lineWidth)

        let side = Self.handleSize
        let hidesHorizontal = box.width < side * 3
        let hidesVertical = box.height < side * 3
        let spots: [(CGFloat, CGFloat, Bool)] = [
            (box.minX, box.minY, false), (box.maxX, box.minY, false),
            (box.minX, box.maxY, false), (box.maxX, box.maxY, false),
            (box.midX, box.minY, hidesHorizontal), (box.midX, box.maxY, hidesHorizontal),
            (box.minX, box.midY, hidesVertical), (box.maxX, box.midY, hidesVertical),
        ]
        for (layer, spot) in zip(handleLayers, spots) {
            layer.frame = CGRect(x: spot.0 - side / 2, y: spot.1 - side / 2, width: side, height: side)
            layer.isHidden = spot.2
        }
    }

    /// Below the box, else above it, else inside at the bottom; always on screen.
    private func barOrigin(size: CGSize, box: CGRect) -> CGPoint {
        let margin: CGFloat = 8
        let gap: CGFloat = 14
        let maxY = bounds.height - topInset - margin - size.height
        let maxX = bounds.width - margin - size.width
        var y = box.minY - gap - size.height
        if y < margin { y = box.maxY + gap }
        if y > maxY { y = box.minY + gap }
        return CGPoint(x: max(margin, min(box.midX - size.width / 2, maxX)).rounded(),
                       y: max(margin, min(y, maxY)).rounded())
    }

    private func setUpCanvas() {
        wantsLayer = true
        canvas.wantsLayer = true
        canvas.frame = bounds
        canvas.autoresizingMask = [.width, .height]
        addSubview(canvas)

        for layer in dimLayers {
            layer.backgroundColor = NSColor.black.withAlphaComponent(0.4).cgColor
            canvas.layer?.addSublayer(layer)
        }
        // Almost clear, because fully clear pixels can let clicks through to the app below.
        boxLayer.backgroundColor = NSColor.black.withAlphaComponent(0.02).cgColor
        boxLayer.borderColor = NSColor.controlAccentColor.cgColor
        boxLayer.borderWidth = Self.lineWidth
        canvas.layer?.addSublayer(boxLayer)
        for layer in handleLayers {
            layer.backgroundColor = NSColor.white.cgColor
            layer.borderColor = NSColor.controlAccentColor.cgColor
            layer.borderWidth = 2
            layer.cornerRadius = Self.handleSize / 2
            canvas.layer?.addSublayer(layer)
        }
    }

    private func setUpBar() {
        sizeLabel.font = .monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
        sizeLabel.textColor = .white
        let help = NSTextField(labelWithString: "Say “take it” or press Return")
        help.font = .systemFont(ofSize: 13)
        help.textColor = NSColor.white.withAlphaComponent(0.8)

        let cancel = AreaButton(title: "Cancel", target: self, action: #selector(cancelPressed))
        let take = AreaButton(title: "Take it", target: self, action: #selector(takePressed))
        take.bezelColor = .controlAccentColor
        for button in [cancel, take] {
            button.refusesFirstResponder = true   // Return and Esc stay with this view.
        }
        takeButton = take

        bar.install([sizeLabel, help, cancel, take])
        bar.isHidden = true
        addSubview(bar)
    }

    private func setUpHint() {
        hintLabel.font = .systemFont(ofSize: 20, weight: .medium)
        hintLabel.textColor = .white
        hintLabel.sizeToFit()
        let label = hintLabel.frame.size
        let size = CGSize(width: ceil(label.width) + 40, height: ceil(label.height) + 24)
        hint.wantsLayer = true
        hint.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.75).cgColor
        hint.layer?.cornerRadius = 14
        hint.frame = CGRect(x: ((bounds.width - size.width) / 2).rounded(),
                            y: ((bounds.height - size.height) / 2).rounded(),
                            width: size.width, height: size.height)
        hintLabel.setFrameOrigin(CGPoint(x: 20, y: 12))
        hint.addSubview(hintLabel)
        hint.isHidden = true
        addSubview(hint)
    }

    @objc private func cancelPressed() { delegate?.areaOverlayCancel(self) }
    @objc private func takePressed() { delegate?.areaOverlayConfirm(self) }

    // MARK: Events

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func globalPoint(_ event: NSEvent) -> CGPoint {
        let point = convert(event.locationInWindow, from: nil)
        return CGPoint(x: point.x + screenFrame.minX, y: point.y + screenFrame.minY)
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeKey()
        let point = globalPoint(event)
        if delegate?.areaOverlay(self, hitAt: point) == .inside { NSCursor.closedHand.set() }
        delegate?.areaOverlay(self, mouseDownAt: point)
    }

    override func mouseDragged(with event: NSEvent) {
        delegate?.areaOverlay(self, mouseDraggedTo: globalPoint(event))
    }

    override func mouseUp(with event: NSEvent) {
        delegate?.areaOverlayMouseUp(self)
        updateCursor(at: globalPoint(event))
    }

    override func mouseMoved(with event: NSEvent) { updateCursor(at: globalPoint(event)) }
    override func mouseEntered(with event: NSEvent) { updateCursor(at: globalPoint(event)) }
    override func cursorUpdate(with event: NSEvent) { updateCursor(at: globalPoint(event)) }

    override func keyDown(with event: NSEvent) {
        guard !event.isARepeat else { return }
        switch event.keyCode {
        case 36, 76: delegate?.areaOverlayConfirm(self)   // Return, keypad Enter
        case 53: delegate?.areaOverlayCancel(self)        // Esc
        default: break
        }
    }

    func updateCursor(at point: CGPoint) {
        // A late event after the selection closed must not change the cursor.
        guard let delegate, window?.isVisible == true else { return }
        let local = CGPoint(x: point.x - screenFrame.minX, y: point.y - screenFrame.minY)
        if !bar.isHidden, bar.frame.contains(local) {
            NSCursor.arrow.set()
            return
        }
        switch delegate.areaOverlay(self, hitAt: point) {
        case .inside:
            NSCursor.openHand.set()
        case .outside:
            NSCursor.crosshair.set()
        case .edges(let edges):
            if edges == .left || edges == .right {
                NSCursor.resizeLeftRight.set()
            } else if edges == .top || edges == .bottom {
                NSCursor.resizeUpDown.set()
            } else {
                NSCursor.crosshair.set()
            }
        }
    }
}

/// The accent outline shown by `flash`; fills its panel.
final class AreaOutlineView: NSView {
    static let lineWidth: CGFloat = 3

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.borderWidth = Self.lineWidth
        layer?.borderColor = NSColor.controlAccentColor.cgColor
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }
}

/// Visible, but lets the overlay behind it receive the mouse.
private final class AreaPassthroughView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

private final class AreaButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Dark rounded bar holding one row of views. Clicks between the buttons do nothing.
private final class AreaBarView: NSView {
    private var stack: NSStackView?
    private static let padding = CGSize(width: 14, height: 9)

    func install(_ views: [NSView]) {
        appearance = NSAppearance(named: .darkAqua)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.8).cgColor
        layer?.cornerRadius = 12

        let stack = NSStackView(views: views)
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.padding.width),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        self.stack = stack
    }

    var fittedSize: CGSize {
        let size = stack?.fittingSize ?? .zero
        return CGSize(width: ceil(size.width) + Self.padding.width * 2,
                      height: ceil(size.height) + Self.padding.height * 2)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {}
    override func mouseDragged(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {}
}
