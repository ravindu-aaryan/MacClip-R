import AVFoundation
import CoreMedia
import Speech
import ClipVoiceCore

/// What every recognition session needs. Built once, after the speech model is installed.
struct SpeechModel {
    let locale: Locale
    let format: AVAudioFormat

    struct Unavailable: LocalizedError {
        var errorDescription: String? { "English speech recognition is not available on this Mac." }
    }

    static func makeTranscriber(locale: Locale) -> DictationTranscriber {
        DictationTranscriber(locale: locale,
                             contentHints: [.shortForm],
                             transcriptionOptions: [],
                             reportingOptions: [.volatileResults, .alternativeTranscriptions, .frequentFinalization],
                             attributeOptions: [])
    }

    /// Downloads the model if needed (the only network use). `onDownload` is called before a download.
    @MainActor
    static func prepare(onDownload: () -> Void) async throws -> SpeechModel {
        guard let locale = await DictationTranscriber.supportedLocale(equivalentTo: Locale(identifier: "en_US")) else {
            throw Unavailable()
        }
        let transcriber = makeTranscriber(locale: locale)
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            onDownload()
            try await request.downloadAndInstall()
        }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw Unavailable()
        }
        return SpeechModel(locale: locale, format: format)
    }
}

/// One transcription result as plain values.
struct SpeechSegment {
    let text: String
    let alternatives: [String]
    let range: CMTimeRange
    let isFinal: Bool

    /// Joins consecutive segments into one phrase; nil if there are no words.
    static func utterance(_ segments: [SpeechSegment]) -> Utterance? {
        func join(_ parts: [String]) -> String {
            parts.joined(separator: " ").split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        }
        let text = join(segments.map(\.text))
        guard !text.isEmpty else { return nil }
        var alternatives: [String] = []
        for index in 0..<(segments.map(\.alternatives.count).max() ?? 0) {
            let other = join(segments.map { index < $0.alternatives.count ? $0.alternatives[index] : $0.text })
            if !other.isEmpty, other != text, !alternatives.contains(other) { alternatives.append(other) }
        }
        return Utterance(text: text, alternatives: alternatives)
    }
}

@MainActor
private final class SpeechOnce {
    private var continuation: CheckedContinuation<Bool, Never>?
    init(_ continuation: CheckedContinuation<Bool, Never>) { self.continuation = continuation }
    func resume(_ value: Bool) {
        continuation?.resume(returning: value)
        continuation = nil
    }
}

/// One analyzer with its transcriber and audio stream. Audio yielded to `input` before the
/// analyzer is ready is buffered, so the first word is not lost.
@MainActor
final class SpeechSession {
    let input: AsyncStream<AnalyzerInput>.Continuation
    /// Final segments so far, and the newest tentative one.
    private(set) var finals: [SpeechSegment] = []
    private(set) var volatile: SpeechSegment?
    private(set) var error: Error?
    var onSegment: ((SpeechSegment) -> Void)?
    /// The analyzer failed or ended by itself.
    var onFailure: (() -> Void)?

    private let stream: AsyncStream<AnalyzerInput>
    private let transcriber: DictationTranscriber
    private let analyzer: SpeechAnalyzer
    private var runTask: Task<Void, Never>?
    private var resultsTask: Task<Void, Never>?
    private var isFinishing = false
    private var isCancelled = false

    init(model: SpeechModel) {
        (stream, input) = AsyncStream.makeStream(of: AnalyzerInput.self)
        transcriber = SpeechModel.makeTranscriber(locale: model.locale)
        analyzer = SpeechAnalyzer(modules: [transcriber],
                                  options: .init(priority: .userInitiated, modelRetention: .processLifetime))
    }

    /// Starts analysis in the background. Call once.
    func run(format: AVAudioFormat, phrases: [String]) {
        resultsTask = Task { [weak self, transcriber] in
            do {
                for try await result in transcriber.results {
                    self?.receive(SpeechSegment(text: String(result.text.characters),
                                                alternatives: result.alternatives.map { String($0.characters) },
                                                range: result.range,
                                                isFinal: result.isFinal))
                }
                self?.fail(nil)
            } catch {
                self?.fail(error)
            }
        }
        runTask = Task { [weak self, analyzer, stream] in
            do {
                let context = AnalysisContext()
                context.contextualStrings[.general] = phrases
                try await analyzer.setContext(context)
                try await analyzer.prepareToAnalyze(in: format)
                try await analyzer.start(inputSequence: stream)
            } catch {
                self?.fail(error)
            }
        }
    }

    /// Ends the audio and waits for the final results. False if they did not arrive within `timeout`.
    func finish(timeout: TimeInterval) async -> Bool {
        isFinishing = true
        input.finish()
        return await withCheckedContinuation { continuation in
            let once = SpeechOnce(continuation)
            Task {
                await self.runTask?.value
                // Without a started input sequence, finalizing would wait forever.
                guard self.error == nil else { return once.resume(false) }
                do {
                    try await self.analyzer.finalizeAndFinishThroughEndOfInput()
                    await self.resultsTask?.value
                    once.resume(self.error == nil)
                } catch {
                    once.resume(false)
                }
            }
            Task {
                try? await Task.sleep(for: .seconds(timeout))
                once.resume(false)
            }
        }
    }

    /// Finalizes audio up to `time`, so the next phrase starts a new result.
    func finalize(through time: CMTime) {
        Task { [analyzer] in try? await analyzer.finalize(through: time) }
    }

    /// Forgets results that were already used, so a session that runs for days does not collect text.
    func discardResults() {
        finals = []
        volatile = nil
    }

    /// Drops the session. No callbacks happen afterwards.
    func cancel() {
        isCancelled = true
        onSegment = nil
        onFailure = nil
        input.finish()
        resultsTask?.cancel()
        Task { [analyzer, runTask] in
            await runTask?.value
            await analyzer.cancelAndFinishNow()
        }
    }

    private func receive(_ segment: SpeechSegment) {
        guard !isCancelled else { return }
        if segment.isFinal {
            finals.append(segment)
            volatile = nil
        } else {
            volatile = segment
        }
        onSegment?(segment)
    }

    private func fail(_ failure: Error?) {
        guard !isCancelled else { return }
        if let failure { error = failure }
        // Results ending is expected only after finish().
        if !isFinishing { onFailure?() }
    }
}

/// The microphone. A new AVAudioEngine per start, released on stop.
@MainActor
final class SpeechMicrophone {
    struct Unavailable: LocalizedError {
        var errorDescription: String? { "No usable microphone." }
    }

    /// The input device changed and capture could not be restarted.
    var onFailure: (() -> Void)?
    private var engine: AVAudioEngine?
    private var observer: NSObjectProtocol?

    func start(format: AVAudioFormat, into continuation: AsyncStream<AnalyzerInput>.Continuation) throws {
        stop()
        let engine = AVAudioEngine()
        let node = engine.inputNode
        let inputFormat = node.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0,
              let converter = AVAudioConverter(from: inputFormat, to: format) else { throw Unavailable() }
        converter.primeMethod = .none
        node.installTap(onBus: 0, bufferSize: 4096, format: inputFormat,
                        block: speechTapBlock(converter: converter, format: format, continuation: continuation))
        self.engine = engine
        observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
        ) { [weak self, weak engine] _ in
            // Posted on an audio thread; the engine must not be released inside the handler.
            DispatchQueue.main.async {
                guard let self, let engine, self.engine === engine else { return }
                do {
                    try self.start(format: format, into: continuation)
                } catch {
                    self.onFailure?()
                }
            }
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            stop()
            throw error
        }
    }

    func stop() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
    }
}

// A free function, so the block is not tied to the main actor: it runs on the audio thread.
private func speechTapBlock(converter: AVAudioConverter,
                            format: AVAudioFormat,
                            continuation: AsyncStream<AnalyzerInput>.Continuation) -> AVAudioNodeTapBlock {
    return { buffer, _ in
        let ratio = format.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 32
        guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return }
        // Used only inside the synchronous convert call below.
        nonisolated(unsafe) var supplied = false
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, inputStatus in
            if supplied {
                inputStatus.pointee = .noDataNow
                return nil
            }
            supplied = true
            inputStatus.pointee = .haveData
            return buffer
        }
        guard status != .error, output.frameLength > 0 else { return }
        continuation.yield(AnalyzerInput(buffer: output))
    }
}
