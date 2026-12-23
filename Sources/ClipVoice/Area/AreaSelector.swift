import AppKit
import ClipVoiceCore

@MainActor
final class AreaSelector: AreaSelecting {
    private struct Session {
        var model: AreaEditModel
        let panels: [OverlayPanel]
        let views: [AreaOverlayView]
        let screenObserver: NSObjectProtocol
        let continuation: CheckedContinuation<AreaSelectionResult, Never>
    }

    private var session: Session?
    private var flashPanel: OverlayPanel?

    init() {}

    // MARK: AreaSelecting

    var isSelecting: Bool { session != nil }

    func select(initial: ScreenArea?) async -> AreaSelectionResult {
        guard session == nil else { return .cancelled }
        return await withCheckedContinuation { (continuation: CheckedContinuation<AreaSelectionResult, Never>) in
            begin(initial: Displays.usable(initial), continuation: continuation)
        }
    }

    @discardableResult
    func confirm() -> Bool {
        guard let area = session?.model.area else { return false }
        finish(.confirmed(area))
        return true
    }

    func cancel() {
        finish(.cancelled)
    }

    func flash(_ area: ScreenArea, duration: TimeInterval) async {
        removeFlash()
        guard let area = Displays.usable(area), let screen = Displays.screen(for: area) else { return }

        // The line lies outside the area, except on sides that touch the edge of the screen.
        let line = AreaOutlineView.lineWidth
        let frame = AreaGeometry.appKitRect(fromLocal: area.rect, screenFrame: screen.frame)
            .insetBy(dx: -line, dy: -line)
            .intersection(screen.frame)
        let panel = OverlayPanel(frame: frame, allowsKey: false, level: .screenSaver)
        panel.ignoresMouseEvents = true
        panel.contentView = AreaOutlineView(frame: CGRect(origin: .zero, size: frame.size))
        panel.setFrame(frame, display: true)
        panel.orderFrontRegardless()
        flashPanel = panel

        try? await Task.sleep(nanoseconds: UInt64(max(0, duration) * 1_000_000_000))
        // A newer flash may have replaced this one.
        if flashPanel === panel { removeFlash() }
    }

    // MARK: Session

    private func begin(initial: ScreenArea?,
                       continuation: CheckedContinuation<AreaSelectionResult, Never>) {
        var displays: [AreaEditModel.Display] = []
        var panels: [OverlayPanel] = []
        var views: [AreaOverlayView] = []
        for screen in NSScreen.screens {
            guard let uuid = Displays.uuid(of: screen) else { continue }
            let view = AreaOverlayView(displayIndex: displays.count, screenFrame: screen.frame,
                                       topInset: screen.safeAreaInsets.top)
            view.delegate = self
            let panel = OverlayPanel(frame: screen.frame, allowsKey: true, level: .screenSaver)
            // Set explicitly, so clear parts of the panel receive clicks too.
            panel.ignoresMouseEvents = false
            panel.acceptsMouseMovedEvents = true
            panel.contentView = view
            panel.initialFirstResponder = view
            panel.setFrame(screen.frame, display: false)
            displays.append(AreaEditModel.Display(uuid: uuid, frame: screen.frame))
            panels.append(panel)
            views.append(view)
        }
        guard !panels.isEmpty else {
            continuation.resume(returning: .cancelled)
            return
        }

        removeFlash()
        let model = AreaEditModel(displays: displays, initial: initial)
        let observer = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.screensChanged() }
        }
        session = Session(model: model, panels: panels, views: views,
                          screenObserver: observer, continuation: continuation)
        refresh()

        for panel in panels { panel.orderFrontRegardless() }
        let activeFrame = Displays.active?.frame
        let mouseIndex = displays.firstIndex { $0.frame == activeFrame } ?? 0
        let keyIndex = model.box?.displayIndex ?? mouseIndex
        panels[keyIndex].makeKeyAndOrderFront(nil)
        panels[keyIndex].makeFirstResponder(views[keyIndex])
        views[mouseIndex].updateCursor(at: NSEvent.mouseLocation)
    }

    /// The only place that ends a selection, so the continuation resumes exactly once.
    private func finish(_ result: AreaSelectionResult) {
        guard let ended = session else { return }
        session = nil
        NotificationCenter.default.removeObserver(ended.screenObserver)
        for view in ended.views { view.delegate = nil }
        for panel in ended.panels { panel.orderOut(nil) }
        NSCursor.arrow.set()
        // This may run inside a click on one of these panels: keep them until that event is done.
        let panels = ended.panels
        DispatchQueue.main.async { withExtendedLifetime(panels) {} }
        ended.continuation.resume(returning: result)
    }

    /// The notification also fires for changes that do not matter here, such as the Dock moving.
    private func screensChanged() {
        guard let session else { return }
        let current = NSScreen.screens.compactMap { screen in
            Displays.uuid(of: screen).map { AreaEditModel.Display(uuid: $0, frame: screen.frame) }
        }
        let known = session.model.displays
        if current.count != known.count || !current.allSatisfy({ known.contains($0) }) {
            cancel()
        }
    }

    private func refresh() {
        guard let session else { return }
        let box = session.model.box
        let canConfirm = session.model.area != nil
        for view in session.views {
            view.update(box: box?.displayIndex == view.displayIndex ? box?.rect : nil,
                        canConfirm: canConfirm, showsHint: box == nil)
        }
    }

    private func removeFlash() {
        flashPanel?.orderOut(nil)
        flashPanel = nil
    }
}

extension AreaSelector: AreaOverlayViewDelegate {
    func areaOverlay(_ view: AreaOverlayView, hitAt point: CGPoint) -> AreaEditModel.Hit {
        session?.model.hit(at: point, displayIndex: view.displayIndex) ?? .outside
    }

    func areaOverlay(_ view: AreaOverlayView, mouseDownAt point: CGPoint) {
        session?.model.beginDrag(at: point, displayIndex: view.displayIndex)
    }

    func areaOverlay(_ view: AreaOverlayView, mouseDraggedTo point: CGPoint) {
        session?.model.continueDrag(to: point)
        refresh()
    }

    func areaOverlayMouseUp(_ view: AreaOverlayView) {
        session?.model.endDrag()
        refresh()
    }

    func areaOverlayConfirm(_ view: AreaOverlayView) { confirm() }
    func areaOverlayCancel(_ view: AreaOverlayView) { cancel() }
}
