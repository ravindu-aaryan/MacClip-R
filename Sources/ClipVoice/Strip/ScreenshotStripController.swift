import AppKit
import ClipVoiceCore
import Combine
import ImageIO

/// Floating row of the latest screenshots at the top of the screen. Never takes focus.
@MainActor
final class ScreenshotStripController: ScreenshotStripPresenting {
    private(set) var isVisible = false

    /// Optional: when set, the strip shows a gear button that calls it.
    var onOpenSettings: (() -> Void)? {
        didSet { stripView.showsSettingsButton = onOpenSettings != nil }
    }

    /// Called from a thumbnail's menu: "Copy Text" and "Edit".
    var onCopyText: ((ScreenshotItem) -> Void)?
    var onEdit: ((ScreenshotItem) -> Void)?

    private static let topGap: CGFloat = 8
    private static let sideMargin: CGFloat = 40
    private static let fadeDuration: TimeInterval = 0.16

    private let panel: OverlayPanel
    private let stripView: StripView
    private let thumbnails = StripThumbnailLoader()
    private var items: [ScreenshotItem] = []
    private var subscriptions: Set<AnyCancellable> = []

    init(settings: AppSettings, model: ScreenshotsModel) {
        let frame = NSRect(x: 0, y: 0, width: 400, height: StripView.height)
        stripView = StripView(frame: frame)
        panel = OverlayPanel(frame: frame, allowsKey: false)
        panel.title = "Screenshots"
        panel.allowsToolTipsWhenApplicationIsInactive = true
        panel.contentView = stripView

        stripView.onClose = { [weak self] in self?.hide() }
        stripView.onSettings = { [weak self] in self?.onOpenSettings?() }

        // Use the delivered values: @Published fires before the property changes.
        model.$items
            .combineLatest(settings.$screenshotCount)
            .sink { [weak self] pair in
                self?.itemsChanged(Array(pair.0.prefix(max(0, pair.1))))
            }
            .store(in: &subscriptions)

        NotificationCenter.default
            .publisher(for: NSApplication.didChangeScreenParametersNotification)
            .sink { [weak self] _ in
                guard let self, self.isVisible else { return }
                self.place(on: self.panel.screen ?? Displays.active)
            }
            .store(in: &subscriptions)
    }

    func show() {
        let wasVisible = isVisible
        isVisible = true
        render(on: Displays.active)
        stripView.scrollToNewest()

        if !wasVisible {
            if !panel.isVisible { panel.alphaValue = 0 }
            panel.orderFrontRegardless()
            fade(to: 1)
        } else {
            panel.orderFrontRegardless()
        }
    }

    func hide() {
        guard isVisible else { return }
        isVisible = false
        fade(to: 0)
    }

    // MARK: Private

    private func itemsChanged(_ newItems: [ScreenshotItem]) {
        guard newItems != items else { return }
        let hasNewFirst = newItems.first?.id != items.first?.id
        items = newItems
        thumbnails.keepOnly(Set(newItems.map(\.id)))
        guard isVisible else { return }     // show() renders
        render(on: panel.screen ?? Displays.active)
        if hasNewFirst { stripView.scrollToNewest() }
    }

    private func render(on screen: NSScreen?) {
        stripView.setItems(items)
        place(on: screen)
        for view in stripView.thumbnailViews {
            view.onCopyText = { [weak self] item in self?.onCopyText?(item) }
            view.onEdit = { [weak self] item in self?.onEdit?(item) }
        }
        for view in stripView.thumbnailViews where view.thumbnail == nil {
            thumbnails.load(view.item) { [weak view] image in
                view?.thumbnail = image
            }
        }
    }

    private func place(on screen: NSScreen?) {
        guard let screen else { return }
        let available = screen.visibleFrame
        let maxWidth = max(200, available.width - Self.sideMargin * 2)
        let width = min(stripView.idealWidth, maxWidth).rounded(.up)
        let frame = NSRect(x: (available.midX - width / 2).rounded(),
                           y: (available.maxY - Self.topGap - StripView.height).rounded(),
                           width: width,
                           height: StripView.height)
        panel.setFrame(frame, display: true)
        stripView.layoutSubtreeIfNeeded()
    }

    private func fade(to alpha: CGFloat) {
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = Self.fadeDuration
            self.panel.animator().alphaValue = alpha
        }, completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                // show() may have been called again while fading out.
                guard let self, !self.isVisible else { return }
                self.panel.orderOut(nil)
            }
        })
    }
}

// MARK: - Thumbnails

/// Decodes small previews off the main thread and caches them by item id.
@MainActor
private final class StripThumbnailLoader {
    typealias Completion = @MainActor @Sendable (NSImage) -> Void

    private var cache: [UUID: NSImage] = [:]
    private var waiting: [UUID: [Completion]] = [:]
    private var wanted: Set<UUID> = []
    private let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "com.clipvoice.strip.thumbnails"
        queue.qualityOfService = .userInitiated
        queue.maxConcurrentOperationCount = 3
        return queue
    }()

    func keepOnly(_ ids: Set<UUID>) {
        wanted = ids
        cache = cache.filter { ids.contains($0.key) }
    }

    /// Does not call back if the file cannot be read; a later call tries again.
    func load(_ item: ScreenshotItem, completion: @escaping Completion) {
        if let image = cache[item.id] {
            completion(image)
            return
        }
        if waiting[item.id] != nil {
            waiting[item.id]?.append(completion)
            return
        }
        waiting[item.id] = [completion]

        let id = item.id
        let url = item.fileURL
        queue.addOperation { [weak self] in
            let decoded = StripDecodedImage.thumbnail(of: url)
            Task { @MainActor [weak self] in
                self?.finish(id, decoded)
            }
        }
    }

    private func finish(_ id: UUID, _ decoded: StripDecodedImage?) {
        let completions = waiting.removeValue(forKey: id) ?? []
        guard let cgImage = decoded?.cgImage else { return }
        let image = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
        if wanted.contains(id) { cache[id] = image }
        completions.forEach { $0(image) }
    }
}

/// CGImage is immutable, so it is safe to hand to another thread.
private struct StripDecodedImage: @unchecked Sendable {
    let cgImage: CGImage

    /// Longest side in pixels: enough for a tile on a Retina display.
    private static let maxPixels = 320

    static func thumbnail(of url: URL) -> StripDecodedImage? {
        let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
        ]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions as CFDictionary),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return StripDecodedImage(cgImage: image)
    }
}
