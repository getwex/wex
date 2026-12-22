#if os(macOS)
import AVFoundation
import FluidAudio
import Foundation

/// Speech to text on this Mac: NVIDIA's Parakeet (English, v2) through
/// FluidAudio, with a word list that fixes names it mishears. The models
/// download once (to Application Support/FluidAudio) on the first
/// dictation; after that they load when Lostty starts, since the first
/// load of each new build takes a minute or more.
actor VoiceEngine {
    static let shared = VoiceEngine()
    private static let pinnedRevisions: Void = {
        ModelRegistry.revisionOverrides["FluidInference/parakeet-tdt-0.6b-v2-coreml"] = "ee09c569f73759e6d44c9bd16766f477b2b36d39"
        ModelRegistry.revisionOverrides["FluidInference/parakeet-ctc-110m-coreml"] = "accdafd8cf8a2ff1cabe3c11e54416b405d409aa"
    }()
    /// Names Parakeet hears as other words without help.
    static let words = ["Wex", "Claude", "Codex", "Gemini", "backtick", "worktree", "tmux", "Ghostty", "GitHub"]
    /// Under half a second of sound has no words yet.
    static let shortest = 8000
    static let sampleRate: Double = 16000
    /// How far behind the end of the recording a word must end before it
    /// shows: the model has heard past it, so it won't take it back.
    static let behind: TimeInterval = 0.7

    private struct Loaded {
        let models: AsrModels
        let manager: AsrManager
        let words: VocabularyBoostingSession?
    }

    private var loading: Task<Loaded, Error>?
    private var last: Task<VoiceHeard, Error>?

    /// The models are on this Mac, so loading them downloads nothing.
    static var isDownloaded: Bool {
        AsrModels.modelsExist(at: AsrModels.defaultCacheDirectory(for: .v2), version: .v2)
    }

    /// Loads the models, downloading them the first time.
    func prepare() async throws {
        _ = try await loaded()
    }

    /// The words in `samples` (16 kHz mono). One pass at a time: FluidAudio
    /// lets go of its models when a pass ends, under any other still going.
    func text(of samples: [Float]) async throws -> String {
        try await heard(samples).text
    }

    /// The words in `samples`, and how many of them, from the first, end
    /// `behind` the end of the recording.
    func heard(_ samples: [Float]) async throws -> VoiceHeard {
        guard samples.count >= Self.shortest else { return VoiceHeard(text: "", settled: 0) }
        let before = last
        let pass = Task {
            _ = try? await before?.value
            return try await self.pass(over: samples)
        }
        last = pass
        return try await pass.value
    }

    private func pass(over samples: [Float]) async throws -> VoiceHeard {
        let loaded = try await loaded()
        try await loaded.manager.loadModels(loaded.models)
        var state = TdtDecoderState.make(decoderLayers: await loaded.manager.decoderLayerCount)
        let result = try await loaded.manager.transcribe(samples, decoderState: &state)
        var text = result.text
        if let words = loaded.words, let timings = result.tokenTimings {
            text = await words.rescore(text: result.text, tokenTimings: timings, audioSamples: samples)?.text ?? result.text
        }
        let count = text.split(whereSeparator: \.isWhitespace).count
        let duration = Double(samples.count) / Self.sampleRate
        let settled = result.tokenTimings.map {
            Self.settled(Self.wordEnds($0.map { ($0.token, $0.endTime) }), duration: duration)
        } ?? max(0, count - 1)
        return VoiceHeard(text: text, settled: min(settled, count))
    }

    /// When each word ends: a token that starts with a space or "▁", or
    /// follows one that is only that, starts a word.
    static func wordEnds(_ tokens: [(token: String, end: TimeInterval)]) -> [TimeInterval] {
        var ends: [TimeInterval] = []
        var starts = true
        for (token, end) in tokens {
            let gap = token.hasPrefix(" ") || token.hasPrefix("\u{2581}")
            guard !token.trimmingCharacters(in: CharacterSet(charactersIn: " \u{2581}")).isEmpty else {
                starts = starts || gap
                continue
            }
            if ends.isEmpty || starts || gap { ends.append(end) } else { ends[ends.count - 1] = end }
            starts = false
        }
        return ends
    }

    /// How many words, from the first, end `behind` the end of the recording.
    static func settled(_ ends: [TimeInterval], duration: TimeInterval) -> Int {
        ends.prefix { $0 <= duration - behind }.count
    }

    private func loaded() async throws -> Loaded {
        if loading == nil { loading = Task { try await Self.load() } }
        do {
            return try await loading!.value
        } catch {
            loading = nil
            throw error
        }
    }

    private static func load() async throws -> Loaded {
        _ = Self.pinnedRevisions
        let models = try await AsrModels.downloadAndLoad(version: .v2)
        let manager = AsrManager(config: .default)
        try await manager.loadModels(models)
        // Without the word list dictation still works, with names misheard.
        let list = try? await VocabularyBoostingSession(
            vocabulary: CustomVocabularyContext(terms: words.map { CustomVocabularyTerm(text: $0) }),
            ctcModels: try await CtcModels.downloadAndLoad(),
            // FluidAudio's settings for dictation, where a wrong word costs more than a miss:
            // `.default` favours recall and turned "testing" into "Gemini".
            thresholds: .init(cbw: 0, minSimilarity: 0.7))
        return Loaded(models: models, manager: manager, words: list)
    }
}

/// The mic, as 16 kHz mono samples kept from `start` on, and how loud it
/// was last.
final class VoiceRecorder: @unchecked Sendable {
    private let engine = AVAudioEngine()
    private let lock = NSLock()
    private let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!
    private var converter: AVAudioConverter?
    private var samples: [Float] = []
    private var rms: Float = 0

    func start() throws {
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        converter = AVAudioConverter(from: format, to: self.format)
        input.installTap(onBus: 0, bufferSize: 4096, format: format) { [weak self] buffer, _ in
            self?.take(buffer)
        }
        engine.prepare()
        try engine.start()
    }

    func stop() {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
    }

    var heard: (samples: [Float], level: Int) {
        lock.withLock { (samples, VoiceLevel.of(rms)) }
    }

    /// The last loudness (RMS), without copying the samples.
    var level: Float {
        lock.withLock { rms }
    }

    private func take(_ buffer: AVAudioPCMBuffer) {
        guard let converter else { return }
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * format.sampleRate / buffer.format.sampleRate) + 64
        guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return }
        var given = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if given {
                status.pointee = .noDataNow
                return nil
            }
            given = true
            status.pointee = .haveData
            return buffer
        }
        guard error == nil, let data = out.floatChannelData?[0], out.frameLength > 0 else { return }
        let chunk = UnsafeBufferPointer(start: data, count: Int(out.frameLength))
        let rms = (chunk.reduce(Float(0)) { $0 + $1 * $1 } / Float(chunk.count)).squareRoot()
        lock.withLock {
            samples.append(contentsOf: chunk)
            self.rms = rms
        }
    }
}
/// What one pass heard: its words, and how many of them, from the first,
/// are far enough behind the end of the recording to show.
struct VoiceHeard: Equatable, Sendable {
    let text: String
    let settled: Int
}
#endif
