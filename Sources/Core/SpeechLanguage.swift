import Foundation

public enum SpeechLanguage: Equatable, Sendable {
    case english
    case chinese
}

/// What one recognizer has heard so far.
public struct RecognitionTrack {
    private var transcript = TranscriptAccumulator()
    private var confidenceSum = 0.0
    private var confidenceWeight = 0

    public init() {}

    public var text: String { transcript.text }

    /// Mean confidence (0...1) over the finalized text, weighted by length. Volatile results
    /// carry no confidence, so this is nil until the first final result.
    public var confidence: Double? {
        confidenceWeight > 0 ? confidenceSum / Double(confidenceWeight) : nil
    }

    /// `confidence` is the sum of confidence times characters over the result's runs, and the
    /// number of characters it covers.
    public mutating func apply(_ text: String, isFinal: Bool, confidence: (sum: Double, weight: Int)? = nil) {
        transcript.apply(text, isFinal: isFinal)
        if isFinal, let confidence {
            confidenceSum += confidence.sum
            confidenceWeight += confidence.weight
        }
    }
}

/// Picks the language of an utterance from an English and a Mandarin recognizer that heard
/// the same audio.
///
/// The Mandarin recognizer writes Han characters when Chinese is spoken, whereas on English
/// speech it either emits Latin words (often misspelled) or misses completely. Meanwhile the
/// English recognizer scores low on Mandarin speech and high on English speech.
public enum LanguagePicker {
    /// Below this the English recognizer is not really hearing English.
    public static let englishConfidenceFloor = 0.55
    /// Confidence advantage required for one recognizer to decisively outvote the other
    /// even when the Mandarin track emitted stray hallucinated Chinese characters.
    public static let confidenceMargin = 0.15
    /// A Han share below this, with a confident English transcript, reads as English
    /// with a Chinese name or word (or a stray Mandarin hallucination) in it.
    public static let mostlyEnglishHanShare = 0.25

    /// Number of Han ideographs in `text`.
    public static func hanCharacterCount(_ text: String) -> Int {
        var han = 0
        for scalar in text.unicodeScalars where scalar.properties.isIdeographic {
            han += 1
        }
        return han
    }

    /// Share of Han ideographs among the letters of `text`, 0 when there are none.
    public static func hanShare(_ text: String) -> Double {
        var han = 0
        var letters = 0
        for scalar in text.unicodeScalars {
            if scalar.properties.isIdeographic {
                han += 1
                letters += 1
            } else if scalar.properties.isAlphabetic {
                letters += 1
            }
        }
        return letters == 0 ? 0 : Double(han) / Double(letters)
    }

    /// The transcript to preview while the user is still speaking.
    ///
    /// Uses finalized confidence margin when available; while volatile-only, requires meaningful
    /// Han share (`>= mostlyEnglishHanShare`) before flipping to Mandarin so a single hallucinated
    /// Chinese character ("哎", "的") in an English sentence does not flash garbled mixed text.
    public static func liveLeader(english: RecognitionTrack, chinese: RecognitionTrack) -> SpeechLanguage {
        if let enConf = english.confidence, let zhConf = chinese.confidence {
            if enConf >= zhConf + confidenceMargin, !english.text.isEmpty { return .english }
            if zhConf >= enConf + confidenceMargin, !chinese.text.isEmpty { return .chinese }
        }
        if english.text.isEmpty { return .chinese }
        let han = hanShare(chinese.text)
        if han >= mostlyEnglishHanShare { return .chinese }
        return .english
    }

    /// The transcript to commit. `hint` is the language of the input mode, used only when the
    /// two recognizers are genuinely tied in confidence.
    public static func winner(
        english: RecognitionTrack, chinese: RecognitionTrack, hint: SpeechLanguage?
    ) -> SpeechLanguage {
        let han = hanShare(chinese.text)
        // The Mandarin recognizer wrote no Chinese: English speech, or nothing at all.
        if han == 0 { return english.text.isEmpty ? .chinese : .english }
        // The English recognizer heard nothing usable.
        if english.text.isEmpty { return .chinese }

        let enConf = english.confidence
        let zhConf = chinese.confidence

        // When both tracks finalized with confidence, let a clear confidence advantage decide
        // before falling back to the input-mode hint. This prevents a low-confidence Mandarin
        // hallucination ("哎，want to open...", "哈喽", "恳切Ainley please") from overriding a
        // high-confidence English transcript.
        if let enConf, let zhConf {
            if enConf >= englishConfidenceFloor, enConf >= zhConf + confidenceMargin {
                return .english
            }
            if enConf >= 0.45, enConf >= zhConf + 0.20, han < 0.40 {
                return .english
            }
            if zhConf >= enConf + confidenceMargin {
                return .chinese
            }
        }

        // Neither track finalized (e.g. finalize timeout): keep English if the Mandarin track is
        // mostly Latin with only stray Han characters.
        guard let enConf else {
            if zhConf == nil, han < mostlyEnglishHanShare { return .english }
            return .chinese
        }

        guard enConf >= englishConfidenceFloor else { return .chinese }

        // Both tracks are genuinely convinced and close in confidence.
        if let hint { return hint }
        return han < mostlyEnglishHanShare ? .english : .chinese
    }
}
