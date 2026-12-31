import AVFoundation
import CadenceCore

/// Where a `VoiceSession` gets its audio. The analyzer pipeline does not care whether
/// it is the microphone or, in the self-test, a file.
protocol AudioFeed: AnyObject {
    /// Meter position (0...1) of the audio being captured. Called on the audio thread.
    var onLevel: ((Float) -> Void)? { get set }
    /// True when audio only exists once capture has started and while the user speaks (the
    /// microphone); false when it is all there up front (a file).
    var isLive: Bool { get }

    /// Starts capturing, before the analyzer is ready: what is heard meanwhile is held for
    /// `connect`, so the first words are neither lost nor waited for. Does nothing for a file.
    func start() async throws
    /// Delivers audio in `target` format: first what was held, then each new buffer as it comes
    /// (the microphone), or the whole file, returning once it has all been delivered.
    func connect(target: AVAudioFormat, yield: @escaping (AVAudioPCMBuffer) -> Void) async throws
    func stop()
}

/// Converts buffers to the analyzer's preferred format.
final class BufferConverter {
    private let target: AVAudioFormat
    private var converter: AVAudioConverter?

    init(target: AVAudioFormat) {
        self.target = target
    }

    func convert(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        if buffer.format == target { return buffer }
        if converter?.inputFormat != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: target)
        }
        guard let converter else { return nil }

        let ratio = target.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 1024
        guard let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return nil }

        var supplied = false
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
        guard status != .error, error == nil, output.frameLength > 0 else { return nil }
        return output
    }
}

/// A 16 kHz mono copy of what the microphone hears, for Whisper. Appended on the audio thread.
final class SampleRecorder: @unchecked Sendable {
    static let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!

    private let lock = NSLock()
    private var samples: [Float] = []
    private let converter = BufferConverter(target: SampleRecorder.format)

    func append(_ buffer: AVAudioPCMBuffer) {
        guard let converted = converter.convert(buffer), let data = converted.floatChannelData?[0] else { return }
        let chunk = UnsafeBufferPointer(start: data, count: Int(converted.frameLength))
        lock.withLock { samples.append(contentsOf: chunk) }
    }

    var recorded: [Float] { lock.withLock { samples } }
}

/// Live microphone capture through `AVAudioEngine`.
///
/// One engine serves every utterance: voice processing (echo cancellation, noise suppression and
/// automatic gain, as system dictation has) is set up once, and restarting a configured engine is
/// quicker than building a new one at each key press.
final class MicrophoneFeed: AudioFeed {
    var onLevel: ((Float) -> Void)?
    let isLive = true
    /// Also gets every buffer, when set before `start`.
    var recorder: SampleRecorder?

    nonisolated(unsafe) private static var engine = AVAudioEngine()
    nonisolated(unsafe) private static var voiceProcessing = false
    /// The feed whose tap is on the shared engine. A feed stopping late must not stop its successor.
    nonisolated(unsafe) private static weak var owner: MicrophoneFeed?
    private static let engineLock = NSLock()

    /// Audio heard before `connect`, and where audio goes after it. Guarded by `lock`.
    private let lock = NSLock()
    private var held: [AVAudioPCMBuffer] = []
    private var sink: ((AVAudioPCMBuffer) -> Void)?
    private var converter: BufferConverter?
    private var conversionFailed = false

    func start() async throws {
        try await Self.requireAccess()
        try Self.engineLock.withLock { try startEngine() }
    }

    private func startEngine() throws {
        let engine = Self.engine
        if engine.isRunning { engine.stop() }
        engine.inputNode.removeTap(onBus: 0)
        Self.owner = self
        Self.enableVoiceProcessing(engine)

        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw VoiceError.noInputDevice }

        Log.ime.info("microphone format: \(format.description, privacy: .public)")
        let recorder = recorder
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            // Voice processing delivers several channels (7 on a MacBook) with the cleaned-up voice
            // in the first; a converter cannot mix those down. Only the first goes on.
            guard let self, let mono = Self.firstChannel(of: buffer) else { return }
            recorder?.append(mono)
            if let channel = mono.floatChannelData?[0] {
                let rms = AudioLevel.rms(UnsafeBufferPointer(start: channel, count: Int(mono.frameLength)))
                self.onLevel?(AudioLevel.meter(rms: rms))
            }
            self.receive(mono)
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            // Voice processing can fail on some devices: plain capture beats none.
            input.removeTap(onBus: 0)
            Log.ime.error("microphone start failed: \(error.localizedDescription, privacy: .public)")
            guard Self.voiceProcessing else { throw VoiceError.engine(error.localizedDescription) }
            Self.engine = AVAudioEngine()
            Self.voiceProcessing = false
            Self.voiceProcessingFailed = true
            try startEngine()
        }
    }

    /// Set once something went wrong with voice processing: not retried in this process.
    nonisolated(unsafe) private static var voiceProcessingFailed = false

    private static func enableVoiceProcessing(_ engine: AVAudioEngine) {
        guard !voiceProcessing, !voiceProcessingFailed else { return }
        do {
            try engine.inputNode.setVoiceProcessingEnabled(true)
            // Leave the music and calls the user has playing alone.
            engine.inputNode.voiceProcessingOtherAudioDuckingConfiguration =
                AVAudioVoiceProcessingOtherAudioDuckingConfiguration(enableAdvancedDucking: false, duckingLevel: .min)
            voiceProcessing = true
            Log.ime.info("microphone: voice processing on")
        } catch {
            voiceProcessingFailed = true
            Log.ime.error("microphone: voice processing unavailable: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// A mono copy of the first channel of a float buffer.
    static func firstChannel(of buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard let source = buffer.floatChannelData?[0],
            let format = AVAudioFormat(
                commonFormat: .pcmFormatFloat32, sampleRate: buffer.format.sampleRate, channels: 1, interleaved: false),
            let mono = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: buffer.frameLength),
            let target = mono.floatChannelData?[0]
        else { return nil }
        mono.frameLength = buffer.frameLength
        target.update(from: source, count: Int(buffer.frameLength))
        return mono
    }

    /// Audio thread.
    private func receive(_ buffer: AVAudioPCMBuffer) {
        lock.withLock {
            if let sink, let converter {
                if let converted = converter.convert(buffer) {
                    sink(converted)
                } else if !conversionFailed {
                    conversionFailed = true
                    Log.ime.error("microphone: cannot convert \(buffer.format.description, privacy: .public)")
                }
            } else {
                held.append(buffer)  // already a copy of its own
            }
        }
    }

    func connect(target: AVAudioFormat, yield: @escaping (AVAudioPCMBuffer) -> Void) async throws {
        lock.withLock {
            let converter = BufferConverter(target: target)
            for buffer in held {
                if let converted = converter.convert(buffer) { yield(converted) }
            }
            held = []
            self.converter = converter
            sink = yield
        }
    }

    func stop() {
        Self.engineLock.withLock {
            guard Self.owner === self else { return }
            Self.owner = nil
            Self.engine.inputNode.removeTap(onBus: 0)
            if Self.engine.isRunning { Self.engine.stop() }
        }
        lock.withLock {
            sink = nil
            held = []
        }
    }

    private static func requireAccess() async throws {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            return
        case .notDetermined:
            // The TCC prompt attributes to this bundle via NSMicrophoneUsageDescription.
            guard await AVCaptureDevice.requestAccess(for: .audio) else { throw VoiceError.microphoneDenied }
        default:
            throw VoiceError.microphoneDenied
        }
    }
}

/// Feeds an audio file through the pipeline as fast as the analyzer accepts it.
/// Used by `--selftest-speech`; it needs no microphone permission.
final class FileFeed: AudioFeed {
    var onLevel: ((Float) -> Void)?
    let isLive = false

    private let url: URL

    init(url: URL) {
        self.url = url
    }

    func start() async throws {}

    func connect(target: AVAudioFormat, yield: @escaping (AVAudioPCMBuffer) -> Void) async throws {
        let file = try AVAudioFile(forReading: url)
        let converter = BufferConverter(target: target)
        while file.framePosition < file.length {
            guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 4096) else { break }
            try file.read(into: buffer)
            if buffer.frameLength == 0 { break }
            if let converted = converter.convert(buffer) { yield(converted) }
        }
    }

    func stop() {}
}
