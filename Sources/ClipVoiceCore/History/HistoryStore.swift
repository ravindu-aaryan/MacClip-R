import AppKit
import Combine
import CryptoKit
import ImageIO
import UniformTypeIdentifiers

/// What the image worker produced; written on the disk queue, read on the main thread.
private final class HistoryImageJob: @unchecked Sendable {
    enum Outcome: Sendable {
        case saved(ClipImage, bytes: Int)
        case failed
    }

    private let lock = NSLock()
    private var stored: Outcome?

    var outcome: Outcome? {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}

/// A copy that waits for an earlier image, so entries are added in copy order.
private struct HistoryPendingCopy {
    enum Source {
        case ready(ClipContent)
        case image(HistoryImageJob)
    }

    let source: Source
    let date: Date
    let sourceApp: String?
    let sourceBundleID: String?
}

/// Watches the pasteboard, keeps the history and saves it. Clipboard text is never logged.
@MainActor
public final class HistoryStore: HistoryStoring {
    public let model = HistoryModel()

    /// Images with more data than this are not stored.
    var maximumImageBytes = 50_000_000
    /// All stored images together; the oldest unpinned ones are dropped first.
    var totalImageBytes = 500_000_000

    private let settings: AppSettings
    private let images: HistoryImageStore
    private let frontmostApp: @MainActor () -> (name: String?, bundleID: String?)
    private var pins: [PinnedClip] = []
    private var pending: [HistoryPendingCopy] = []
    private var imageSizes: [String: Int] = [:]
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
    /// Serial, for saving, writing images and removing unused ones, so that clean-up
    /// can never run while a capture is writing its file.
    private let diskQueue = DispatchQueue(label: "com.clipvoice.history.disk", qos: .userInitiated)

    public init(settings: AppSettings,
                persistence: HistoryPersistence = HistoryPersistence(),
                pasteboard: PasteboardReading? = nil,
                images: HistoryImageStore = HistoryImageStore(),
                frontmostApp: @escaping @MainActor () -> (name: String?, bundleID: String?) = {
                    let app = NSWorkspace.shared.frontmostApplication
                    return (app?.localizedName, app?.bundleIdentifier)
                }) {
        let reader: PasteboardReading = pasteboard ?? GeneralPasteboardReader()
        self.settings = settings
        self.images = images
        self.frontmostApp = frontmostApp
        self.persistence = persistence
        // The windows load thumbnails through this.
        HistoryImageStore.current = images
        self.pasteboard = reader
        let archive = persistence.load()
        list = HistoryList(items: archive.items, limit: settings.historyLimit)
        lastChangeCount = reader.changeCount
        model.items = list.items
        pins = archive.pins.sorted { $0.number < $1.number }
        model.pins = pins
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
        finishImages()
        saveTask?.cancel()
        saveTask = nil
        enqueueSave()
        Self.wait(for: diskQueue)
    }

    /// Waits for images that are still being written and adds them.
    func finishImages() {
        Self.wait(for: diskQueue)
        addPending()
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

        guard types.isDisjoint(with: PasteboardMarkers.skipped) else { return }
        // Chosen by type, without reading. Finder also offers names as text; Office also offers pictures.
        let isFiles = types.contains(.fileURL)
        let isText = !isFiles && types.contains(.string)
        guard isFiles || isText || types.contains(.png) || types.contains(.tiff) else { return }

        let app = frontmostApp()
        if let bundleID = app.bundleID, settings.ignoredApps.contains(where: { $0.bundleID == bundleID }) {
            return
        }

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

        // If the clipboard changed meanwhile, what was read may belong to content that must be skipped.
        let source: HistoryPendingCopy.Source
        if isFiles {
            let urls = pasteboard.readFileURLs()
            guard !urls.isEmpty, pasteboard.changeCount == count else { return }
            source = .ready(.files(urls))
        } else if isText {
            guard let text = pasteboard.readString(), pasteboard.changeCount == count else { return }
            source = .ready(.text(text))
        } else {
            guard let data = pasteboard.readImage(), data.count <= maximumImageBytes,
                  pasteboard.changeCount == count else { return }
            let job = HistoryImageJob()
            Self.process(data, job: job, images: images, on: diskQueue) { [weak self] in
                MainActor.assumeIsolated { self?.addPending() }
            }
            source = .image(job)
        }
        pending.append(HistoryPendingCopy(source: source, date: Date(), sourceApp: app.name,
                                          sourceBundleID: app.bundleID))
        addPending()
    }

    /// Adds waiting copies, stopping at the first image that is not ready.
    private func addPending() {
        while let next = pending.first {
            let content: ClipContent
            switch next.source {
            case .ready(let ready):
                content = ready
            case .image(let job):
                guard let outcome = job.outcome else {
                    commit()
                    return
                }
                guard case .saved(let image, let bytes) = outcome else {
                    pending.removeFirst()
                    continue
                }
                imageSizes[image.fileName] = bytes
                content = .image(image)
            }
            pending.removeFirst()
            list.add(content: content, date: next.date, sourceApp: next.sourceApp,
                     sourceBundleID: next.sourceBundleID)
        }
        trimImages()
        commit()
    }

    private func trimImages() {
        guard list.items.contains(where: { Self.imageName($0) != nil }) else { return }
        let pinned = Set(pins.compactMap { Self.imageName($0.item) })
        var total = pinned.union(list.items.compactMap(Self.imageName))
            .reduce(0) { $0 + size(of: $1) }
        for item in list.items.reversed() where total > totalImageBytes {
            guard let name = Self.imageName(item), !pinned.contains(name) else { continue }
            total -= size(of: name)
            list.remove(id: item.id)
        }
    }

    private func size(of fileName: String) -> Int {
        if let known = imageSizes[fileName] { return known }
        let size = images.size(of: fileName)
        imageSizes[fileName] = size
        return size
    }

    private nonisolated static func imageName(_ item: ClipItem) -> String? {
        if case .image(let image) = item.content { return image.fileName }
        return nil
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
        pending.removeAll()
        list.clear()
        commit()
    }

    @discardableResult
    public func addText(_ text: String, sourceApp: String?) -> Bool {
        let added = list.add(text, date: Date(), sourceApp: sourceApp)
        commit()
        return added
    }

    public func pasteContent(for item: ClipItem) async throws -> PasteContent {
        switch item.content {
        case .text(let text):
            return .text(text)
        case .files(let urls):
            guard urls.allSatisfy({ FileManager.default.fileExists(atPath: $0.path) }) else {
                throw ClipVoiceError.itemUnavailable
            }
            return .files(urls)
        case .image(let image):
            let images = self.images
            let name = image.fileName
            do {
                return .image(png: try await Task.detached { try images.load(name) }.value)
            } catch {
                throw ClipVoiceError.itemUnavailable
            }
        }
    }

    public func pin(number: Int) -> PinnedClip? {
        pins.first { $0.number == number }
    }

    @discardableResult
    public func pinItem(id: UUID) -> Int? {
        guard let item = list.items.first(where: { $0.id == id }) else { return nil }
        if let existing = pins.first(where: { HistoryList.isSameContent($0.item.content, item.content) }) {
            return existing.number
        }
        let used = Set(pins.map(\.number))
        guard let number = (1...99).first(where: { !used.contains($0) }) else { return nil }
        pins.append(PinnedClip(number: number, item: item))
        pins.sort { $0.number < $1.number }
        commit()
        return number
    }

    @discardableResult
    public func unpin(number: Int) -> Bool {
        guard let index = pins.firstIndex(where: { $0.number == number }) else { return false }
        pins.remove(at: index)
        commit()
        return true
    }

    /// Publishes the list and pins and schedules a save, if anything changed.
    private func commit() {
        guard list.items != model.items || pins != model.pins else { return }
        if list.items != model.items { model.items = list.items }
        if pins != model.pins { model.pins = pins }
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
        let archive = HistoryArchive(items: list.items, pins: pins)
        // While an image is on its way its file is not in the list yet, so clean up another time.
        let used = pending.isEmpty
            ? Set((archive.items + archive.pins.map(\.item)).compactMap(Self.imageName))
            : nil
        Self.write(archive, to: persistence, keeping: used, of: images, on: diskQueue)
    }

    // nonisolated: these closures run on the disk queue.
    private nonisolated static func write(_ archive: HistoryArchive, to persistence: HistoryPersistence,
                                          keeping used: Set<String>?, of images: HistoryImageStore,
                                          on queue: DispatchQueue) {
        queue.async {
            // A failed save is ignored: the list stays in memory and the next change saves it again.
            // The old file may still use the images, so none are removed then.
            guard (try? persistence.save(archive)) != nil else { return }
            if let used { images.removeAll(except: used) }
        }
    }

    private nonisolated static func process(_ data: Data, job: HistoryImageJob, images: HistoryImageStore,
                                            on queue: DispatchQueue, done: @escaping @Sendable () -> Void) {
        queue.async {
            job.outcome = Self.store(data, in: images)
            DispatchQueue.main.async(execute: done)
        }
    }

    /// Decodes, converts to PNG if needed, hashes and writes.
    private nonisolated static func store(_ data: Data, in images: HistoryImageStore) -> HistoryImageJob.Outcome {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return .failed }
        var png = data
        if (CGImageSourceGetType(source) as String?) != UTType.png.identifier {
            let output = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(
                output, UTType.png.identifier as CFString, 1, nil) else { return .failed }
            CGImageDestinationAddImageFromSource(destination, source, 0, nil)
            guard CGImageDestinationFinalize(destination) else { return .failed }
            png = output as Data
        }
        let digest = SHA256.hash(data: png).map { String(format: "%02x", $0) }.joined()
        guard let name = try? images.save(png: png) else { return .failed }
        let clip = ClipImage(fileName: name, width: image.width, height: image.height, digest: digest)
        return .saved(clip, bytes: png.count)
    }

    private nonisolated static func wait(for queue: DispatchQueue) {
        queue.sync {}
    }
}
