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
    public static let englishConfidenceFloor = 0.6
    /// A Han share below this, with a confident English transcript, reads as English
    /// with a Chinese name or word in it.
    public static let mostlyEnglishHanShare = 0.25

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

    /// The transcript to preview while the user is still speaking. Volatile results have no
    /// confidence, so this goes by script alone.
    public static func liveLeader(english: RecognitionTrack, chinese: RecognitionTrack) -> SpeechLanguage {
        if hanShare(chinese.text) > 0 { return .chinese }
        return english.text.isEmpty ? .chinese : .english
    }

    /// The transcript to commit. `hint` is the language of the input mode, used only when the
    /// two recognizers are equally sure of themselves.
    public static func winner(
        english: RecognitionTrack, chinese: RecognitionTrack, hint: SpeechLanguage?
    ) -> SpeechLanguage {
        let han = hanShare(chinese.text)
        // The Mandarin recognizer wrote no Chinese: English speech, or nothing at all.
        if han == 0 { return english.text.isEmpty ? .chinese : .english }
        // It did, and the English recognizer is not convinced by what it heard.
        guard let confidence = english.confidence, confidence >= englishConfidenceFloor, !english.text.isEmpty
        else { return .chinese }
        // Both are convinced.
        if let hint { return hint }
        return han < mostlyEnglishHanShare ? .english : .chinese
    }
}
