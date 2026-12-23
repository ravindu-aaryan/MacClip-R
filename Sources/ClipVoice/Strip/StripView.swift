import AppKit
import ClipVoiceCore

/// Glass background plus content. The controller sizes the panel from `idealWidth`.
final class StripView: NSView {
    static let height: CGFloat = 150

    var onClose: (() -> Void)? {
        get { content.onClose }
        set { content.onClose = newValue }
    }
    var onSettings: (() -> Void)? {
        get { content.onSettings }
        set { content.onSettings = newValue }
    }
    var showsSettingsButton: Bool {
        get { content.showsSettingsButton }
        set { content.showsSettingsButton = newValue }
    }
    var thumbnailViews: [StripThumbnailView] { content.thumbnailViews }
    var idealWidth: CGFloat { content.idealWidth }

    private let content: StripContentView

    override init(frame frameRect: NSRect) {
        let bounds = NSRect(origin: .zero, size: frameRect.size)
        content = StripContentView(frame: bounds)
        super.init(frame: frameRect)

        content.autoresizingMask = [.width, .height]
        let glass = NSGlassEffectView(frame: bounds)
        glass.cornerRadius = 22
        glass.autoresizingMask = [.width, .height]
        glass.contentView = content
        addSubview(glass)

        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Screenshots")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func setItems(_ items: [ScreenshotItem]) { content.setItems(items) }
    func scrollToNewest() { content.scrollToNewest() }
}

/// Scrolling tiles on the left, buttons on the right.
private final class StripContentView: NSView {
    private static let edge: CGFloat = 16
    private static let spacing: CGFloat = 10
    private static let buttonSide: CGFloat = 26
    /// The scroll area is taller than the tiles, so the overlay scroller sits below them.
    private static let scrollInset: CGFloat = 6
    private static let tileBottom: CGFloat = 10

    var onClose: (() -> Void)?
    var onSettings: (() -> Void)?
    var showsSettingsButton = false {
        didSet { settingsButton.isHidden = !showsSettingsButton }
    }
    private(set) var thumbnailViews: [StripThumbnailView] = []

    private let scrollView = StripScrollView()
    private let tilesView = NSView()
    private let emptyLabel = NSTextField(labelWithString: "No screenshots yet. Say “screenshot”.")
    private let closeButton = StripButton()
    private let settingsButton = StripButton()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)

        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = false
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.verticalScrollElasticity = .none
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.documentView = tilesView
        addSubview(scrollView)

        emptyLabel.font = .systemFont(ofSize: 14)
        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.alignment = .center
        emptyLabel.lineBreakMode = .byTruncatingTail
        addSubview(emptyLabel)

        configure(closeButton, symbol: "xmark.circle.fill", title: "Close", action: #selector(closeClicked))
        configure(settingsButton, symbol: "gearshape.fill", title: "Settings", action: #selector(settingsClicked))
        settingsButton.isHidden = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    var idealWidth: CGFloat {
        let main = thumbnailViews.isEmpty ? emptyLabel.intrinsicContentSize.width + 8 : tilesWidth
        return Self.edge + main + Self.spacing + Self.buttonSide + Self.spacing
    }

    private var tilesWidth: CGFloat {
        let count = CGFloat(thumbnailViews.count)
        return max(0, count * StripThumbnailView.size.width + (count - 1) * Self.spacing)
    }

    /// Keeps the views of items that stay, so their images and any running drag are not disturbed.
    func setItems(_ items: [ScreenshotItem]) {
        let old = thumbnailViews
        thumbnailViews = items.map { item in
            old.first { $0.item == item } ?? StripThumbnailView(item: item)
        }
        for view in old where !thumbnailViews.contains(where: { $0 === view }) {
            view.removeFromSuperview()
        }
        for view in thumbnailViews {
            if view.superview !== tilesView { tilesView.addSubview(view) }
            view.refreshTime()
        }
        emptyLabel.isHidden = !thumbnailViews.isEmpty
        scrollView.isHidden = thumbnailViews.isEmpty
        needsLayout = true
    }

    func scrollToNewest() {
        layoutSubtreeIfNeeded()
        scrollView.contentView.scroll(to: .zero)
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    override func layout() {
        super.layout()
        let side = Self.buttonSide
        let buttonX = bounds.maxX - Self.spacing - side
        closeButton.frame = NSRect(x: buttonX, y: bounds.maxY - Self.spacing - side, width: side, height: side)
        settingsButton.frame = NSRect(x: buttonX, y: closeButton.frame.minY - 4 - side, width: side, height: side)

        let mainWidth = max(0, buttonX - Self.spacing - Self.edge)
        scrollView.frame = NSRect(x: Self.edge, y: Self.scrollInset,
                                  width: mainWidth, height: max(0, bounds.height - Self.scrollInset * 2))
        tilesView.frame = NSRect(x: 0, y: 0, width: tilesWidth, height: scrollView.frame.height)

        var x: CGFloat = 0
        for view in thumbnailViews {
            view.frame = NSRect(origin: NSPoint(x: x, y: Self.tileBottom), size: StripThumbnailView.size)
            x += StripThumbnailView.size.width + Self.spacing
        }

        let labelHeight = emptyLabel.intrinsicContentSize.height
        emptyLabel.frame = NSRect(x: Self.edge, y: ((bounds.height - labelHeight) / 2).rounded(),
                                  width: mainWidth, height: labelHeight)
    }

    private func configure(_ button: StripButton, symbol: String, title: String, action: Selector) {
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 16, weight: .regular))
        button.title = ""
        button.imagePosition = .imageOnly
        button.isBordered = false
        button.setButtonType(.momentaryChange)
        button.contentTintColor = .secondaryLabelColor
        button.toolTip = title
        button.setAccessibilityLabel(title)
        button.target = self
        button.action = action
        addSubview(button)
    }

    @objc private func closeClicked() { onClose?() }
    @objc private func settingsClicked() { onSettings?() }
}

/// Works on the first click although the panel is never key.
private final class StripButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Lets an ordinary vertical mouse wheel scroll sideways.
private final class StripScrollView: NSScrollView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func scrollWheel(with event: NSEvent) {
        guard !event.hasPreciseScrollingDeltas, event.scrollingDeltaX == 0, event.scrollingDeltaY != 0,
              let documentView else {
            super.scrollWheel(with: event)
            return
        }
        let limit = max(0, documentView.frame.width - contentView.bounds.width)
        let x = contentView.bounds.origin.x - event.scrollingDeltaY * 24
        contentView.scroll(to: NSPoint(x: min(max(0, x), limit), y: 0))
        reflectScrolledClipView(contentView)
    }
}
