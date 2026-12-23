import AVFoundation
import Combine
import CoreMedia
import ClipVoiceCore

/// Turns speech into `Utterance`s, either while a key is held or continuously.
/// Audio and text are never saved or logged.
@MainActor
final class VoiceListener: VoiceListening {
    var onStatus: ((ListeningStatus) -> Void)?
    var onPartial: ((String) -> Void)?
    var onUtterance: ((Utterance) -> Void)?

    private let settings: AppSettings
    private let phrases: [String]
    private let parser = CommandParser()
    private let microphone = SpeechMicrophone()

    private var isStarted = false
    private var hasFailed = false
    private var mode: ListeningMode = .holdToTalk
    private var holdKey: HoldKey = .rightOption
    private var observers: Set<AnyCancellable> = []
    /// Changes on every teardown; work started for an older value is dropped.
    private var generation = 0
    private var model: SpeechModel?
    private var setupTask: Task<Void, Never>?

    // Hold mode
    private var keyMonitor: HoldKeyMonitor?
    private var held: SpeechSession?
    private var spare: SpeechSession?
    private var releaseTask: Task<Void, Never>?
    /// Finishes phrases one after another, so they are emitted in order.
    private var delivery: Task<Void, Never>?
    private var finishing: [SpeechSession] = []

    // Always mode
    private var live: SpeechSession?
    private var emittedEnd = CMTime.zero
    /// The phrase being spoken: its final parts, then the newest tentative one.
    private var liveFinals: [SpeechSegment] = []
    private var liveTentative: SpeechSegment?
    private var stableText = ""
    private var stableTask: Task<Void, Never>?
    private var restartTask: Task<Void, Never>?
    private var restartDelay = 1

    init(settings: AppSettings, contextualPhrases: [String]) {
        self.settings = settings
        self.phrases = contextualPhrases
        microphone.onFailure = { [weak self] in self?.microphoneFailed() }
    }

    func start() {
        if isStarted {
            if hasFailed { activate() }
            return
        }
        isStarted = true
        mode = settings.listeningMode
        holdKey = settings.holdKey
        settings.$listeningMode.dropFirst().removeDuplicates().sink { [weak self] value in
            guard let self, value != self.mode else { return }
            self.mode = value
            self.activate()
        }.store(in: &observers)
        settings.$holdKey.dropFirst().removeDuplicates().sink { [weak self] value in
            guard let self, value != self.holdKey else { return }
            self.holdKey = value
            if self.mode == .holdToTalk { self.activate() }
        }.store(in: &observers)
        activate()
    }

    func stop() {
        isStarted = false
        observers = []
        tearDown()
        onPartial?("")
        report(.off)
    }

    // MARK: Setup

    private func report(_ status: ListeningStatus) {
        if case .failed = status { hasFailed = true } else { hasFailed = false }
        onStatus?(status)
    }

    private func tearDown() {
        generation += 1
        setupTask?.cancel()
        releaseTask?.cancel()
        clearLivePhrase()
        restartTask?.cancel()
        delivery = nil
        keyMonitor?.stop()
        keyMonitor = nil
        microphone.stop()
        ([held, spare, live].compactMap { $0 } + finishing).forEach { $0.cancel() }
        held = nil
        spare = nil
        live = nil
        finishing = []
    }

    private func activate() {
        tearDown()
        onPartial?("")
        restartDelay = 1

        var needed: [PermissionKind] = [.microphone, .speechRecognition]
        if mode == .holdToTalk { needed.append(.accessibility) }
        let permissions = PermissionCenter()
        if let missing = needed.first(where: { permissions.state(of: $0) != .granted }) {
            report(.failed("Allow \(missing.title) in System Settings."))
            return
        }

        report(.preparing("Preparing speech model…"))
        let current = generation
        setupTask = Task { [weak self] in
            do {
                let model = try await SpeechModel.prepare {
                    guard let self, self.generation == current else { return }
                    self.report(.preparing("Downloading speech model…"))
                }
                guard let self, self.generation == current else { return }
                self.model = model
                switch self.mode {
                case .holdToTalk: self.startHoldMode()
                case .always: self.startLive()
                }
            } catch {
                guard let self, self.generation == current else { return }
                self.report(.failed("Speech model failed: \(error.localizedDescription)"))
            }
        }
    }

    private func makeSession(_ model: SpeechModel) -> SpeechSession {
        let session = SpeechSession(model: model)
        let areaPhrases = settings.namedAreas.map { "screenshot \($0.name)" }
        session.run(format: model.format, phrases: areaPhrases + phrases)
        return session
    }

    private func microphoneFailed() {
        if live != nil {
            restartLive("No usable microphone.")
        } else if held != nil {
            abortHold()
            report(.failed("No usable microphone."))
        }
    }

    // MARK: Hold to talk

    private func startHoldMode() {
        let monitor = HoldKeyMonitor(key: holdKey,
                                     onDown: { [weak self] in self?.keyDown() },
                                     onUp: { [weak self] in self?.keyUp() },
                                     onInterrupt: { [weak self] in self?.abortHold() })
        monitor.start()
        keyMonitor = monitor
        prepareSpare()
        report(.ready)
    }

    private func prepareSpare() {
        guard spare == nil, let model else { return }
        let session = makeSession(model)
        session.onFailure = { [weak self, weak session] in
            // A broken spare is replaced at the next key press.
            guard let self, let session, self.spare === session else { return }
            self.spare = nil
            session.cancel()
        }
        spare = session
    }

    private func keyDown() {
        guard let model else { return }
        // Pressed again during the previous phrase's tail: end that phrase now.
        if releaseTask != nil { endHold() }
        guard held == nil else { return }
        let session = spare ?? makeSession(model)
        spare = nil
        session.onFailure = nil
        session.onSegment = { [weak self, weak session] _ in
            guard let self, let session, self.held === session else { return }
            let segments = session.finals + [session.volatile].compactMap { $0 }
            self.onPartial?(SpeechSegment.utterance(segments)?.text ?? "")
        }
        held = session
        do {
            try microphone.start(format: model.format, into: session.input)
            report(.listening)
        } catch {
            abortHold()
            report(.failed(error.localizedDescription))
        }
    }

    private func keyUp() {
        guard held != nil else { return }
        releaseTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            self?.endHold()
        }
    }

    /// Throws away the current phrase: the user was typing a shortcut, or capture failed.
    private func abortHold() {
        // After the key is released the phrase is complete and is kept.
        guard let session = held, releaseTask == nil else { return }
        held = nil
        microphone.stop()
        session.cancel()
        onPartial?("")
        report(.ready)
        prepareSpare()
    }

    private func endHold() {
        releaseTask?.cancel()
        releaseTask = nil
        guard let session = held else { return }
        held = nil
        microphone.stop()
        report(.ready)
        finishing.append(session)
        let current = generation
        let previous = delivery
        delivery = Task { [weak self] in
            await previous?.value
            let finished = await session.finish(timeout: 2)
            guard let self, self.generation == current else { return }
            // Without all finals, the latest tentative text stands in for the rest.
            let utterance = SpeechSegment.utterance(session.finals + [session.volatile].compactMap { $0 })
            let failure = session.error
            if !finished { session.cancel() }
            self.finishing.removeAll { $0 === session }
            if self.held == nil { self.onPartial?("") }
            if let utterance {
                self.onUtterance?(utterance)
            } else if let failure, self.held == nil {
                self.report(.failed("Speech recognition failed: \(failure.localizedDescription)"))
            }
            // The callback may have stopped or restarted us.
            if self.generation == current { self.prepareSpare() }
        }
    }

    // MARK: Always listening

    private func startLive() {
        guard let model else { return }
        emittedEnd = .zero
        clearLivePhrase()
        let session = makeSession(model)
        session.onSegment = { [weak self] segment in self?.liveSegment(segment) }
        session.onFailure = { [weak self, weak session] in
            let reason = session?.error?.localizedDescription ?? "it stopped."
            self?.restartLive("Speech recognition failed: \(reason)")
        }
        live = session
        do {
            try microphone.start(format: model.format, into: session.input)
            report(.listening)
        } catch {
            restartLive(error.localizedDescription)
        }
    }

    private func restartLive(_ message: String) {
        clearLivePhrase()
        microphone.stop()
        live?.cancel()
        live = nil
        onPartial?("")
        report(.failed(message))
        let delay = restartDelay
        restartDelay = min(restartDelay * 2, 30)
        let current = generation
        restartTask?.cancel()
        restartTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self, self.generation == current else { return }
            self.startLive()
        }
    }

    /// Results are collected until the speaker pauses: the recognizer may finalize "paste seven" as
    /// "paste" and then "seven", and acting on the first part would paste the wrong item.
    private func liveSegment(_ segment: SpeechSegment) {
        restartDelay = 1
        live?.discardResults()      // kept here instead
        // Audio already emitted must not fire a second time.
        guard segment.range.start >= emittedEnd else { return }
        if segment.isFinal {
            liveFinals.append(segment)
            liveTentative = nil
        } else {
            liveTentative = segment
        }

        guard let phrase = SpeechSegment.utterance(livePhrase) else {
            clearLivePhrase()
            onPartial?("")
            return
        }
        let hasNewFinal = segment.isFinal && SpeechSegment.utterance([segment]) != nil
        // Repeated tentative results with the same text do not count as speech.
        guard phrase.text != stableText || hasNewFinal else { return }
        stableText = phrase.text
        onPartial?(phrase.text)
        stableTask?.cancel()
        let pause = pauseAfter(phrase.text)
        stableTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(pause))
            guard !Task.isCancelled else { return }
            self?.emitLivePhrase()
        }
    }

    /// Seconds of silence that end this phrase. A command that no further word can change needs less.
    private func pauseAfter(_ text: String) -> Double {
        let context = CommandContext(mode: .always,
                                     wakeWordRequired: settings.wakeWordEnabled,
                                     areaNames: settings.namedAreas.map(\.name))
        return parser.isFinished(text, context: context) ? min(settings.phrasePause, 0.5) : settings.phrasePause
    }

    private var livePhrase: [SpeechSegment] {
        liveFinals + [liveTentative].compactMap { $0 }
    }

    private func clearLivePhrase() {
        stableTask?.cancel()
        stableText = ""
        liveFinals = []
        liveTentative = nil
    }

    private func emitLivePhrase() {
        let segments = livePhrase
        guard let live, let utterance = SpeechSegment.utterance(segments) else { return }
        emittedEnd = segments.reduce(emittedEnd) { CMTimeMaximum($0, $1.range.end) }
        if liveTentative != nil { live.finalize(through: emittedEnd) }
        clearLivePhrase()
        onPartial?("")
        onUtterance?(utterance)
    }
}
