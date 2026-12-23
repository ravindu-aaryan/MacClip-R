import AppKit
import Combine

/// Watches the pasteboard, keeps the history and saves it. Clipboard text is never logged.
@MainActor
public final class HistoryStore: HistoryStoring {
    public let model = HistoryModel()

    private let persistence: HistoryPersistence
    private let pasteboard: PasteboardReading
    private var list: HistoryList
    private var lastChangeCount: Int
    /// A change skipped only because macOS would ask; a user-initiated capture may still read it.
    private var askSkippedCount: Int?
    private var pollTimer: Timer?
    private var saveTask: Task<Void, Never>?
    private var hasUnsavedChanges = false
    private var limitObserver: AnyCancellable?
    private let saveQueue = DispatchQueue(label: "com.clipvoice.history.save", qos: .utility)

    public init(settings: AppSettings,
                persistence: HistoryPersistence = HistoryPersistence(),
                pasteboard: PasteboardReading? = nil) {
        let reader: PasteboardReading = pasteboard ?? GeneralPasteboardReader()
        self.persistence = persistence
        self.pasteboard = reader
        list = HistoryList(items: persistence.load(), limit: settings.historyLimit)
        lastChangeCount = reader.changeCount
        model.items = list.items
        limitObserver = settings.$historyLimit.sink { [weak self] limit in
            self?.list.setLimit(limit)
            self?.commit()
        }
    }

    public func start() {
        pollTimer?.invalidate()
        // What is already on the clipboard is not imported.
        lastChangeCount = pasteboard.changeCount
        askSkippedCount = nil
        let timer = Timer(timeInterval: 0.4, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.captureNow(userInitiated: false)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    public func stop() {
        pollTimer?.invalidate()
        pollTimer = nil
        saveTask?.cancel()
        saveTask = nil
        enqueueSave()
        Self.wait(for: saveQueue)
    }

    public func captureNow(userInitiated: Bool) {
        let count = pasteboard.changeCount
        guard count != lastChangeCount || (userInitiated && count == askSkippedCount) else { return }
        let types = pasteboard.types
        // An app clears the clipboard before filling it, and filling does not change the count again.
        guard !types.isEmpty else { return }
        // Marked as seen before reading, so each change is handled once.
        lastChangeCount = count
        askSkippedCount = nil

        guard types.isDisjoint(with: PasteboardMarkers.skipped), types.contains(.string) else { return }

        switch pasteboard.accessBehavior {
        case .alwaysAllow, .default:
            break
        case .ask:
            guard userInitiated else {
                askSkippedCount = count
                return
            }
        case .alwaysDeny:
            return
        @unknown default:
            return
        }

        // If the clipboard changed meanwhile, the text may belong to content that must be skipped.
        guard let text = pasteboard.readString(), pasteboard.changeCount == count else { return }
        list.add(text, date: Date(), sourceApp: NSWorkspace.shared.frontmostApplication?.localizedName)
        commit()
    }

    public func item(number: Int) -> ClipItem? {
        list.item(number: number)
    }

    public func moveToTop(id: UUID) {
        list.moveToTop(id: id)
        commit()
    }

    public func remove(id: UUID) {
        list.remove(id: id)
        commit()
    }

    public func clear() {
        list.clear()
        commit()
    }

    /// Publishes the list and schedules a save, if anything changed.
    private func commit() {
        guard list.items != model.items else { return }
        model.items = list.items
        hasUnsavedChanges = true
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            self?.enqueueSave()
        }
    }

    private func enqueueSave() {
        guard hasUnsavedChanges else { return }
        hasUnsavedChanges = false
        Self.write(list.items, to: persistence, on: saveQueue)
    }

    // nonisolated: these closures run on the save queue.
    private nonisolated static func write(_ items: [ClipItem], to persistence: HistoryPersistence,
                                          on queue: DispatchQueue) {
        // A failed save is ignored: the list stays in memory and the next change saves it again.
        queue.async { try? persistence.save(items) }
    }

    private nonisolated static func wait(for queue: DispatchQueue) {
        queue.sync {}
    }
}
