/// Assembles the running transcript from SpeechTranscriber / DictationTranscriber results.
///
/// Final results are permanent and arrive in order. A volatile result is the
/// recognizer's current guess for the audio after the last final one, so each
/// new volatile result replaces the previous one.
public struct TranscriptAccumulator {
    public private(set) var finalized = ""
    public private(set) var volatile = ""

    public init() {}

    public var text: String { finalized + volatile }

    public mutating func apply(_ text: String, isFinal: Bool) {
        if isFinal {
            finalized += text
            volatile = ""
        } else {
            volatile = text
        }
    }
}
