import Speech

/// Which of Apple's on-device recognizers transcribes.
enum SpeechModel: Equatable {
    /// `SpeechTranscriber`: the newer long-form model, built for meetings and notes.
    case speech
    /// `DictationTranscriber`: the model behind the system's own dictation (the F5 key). Tuned for
    /// short, close-up speech; it punctuates, and its Mandarin model keeps English words as English.
    case dictation

    /// One part of the transcript: final text is permanent, volatile text is the current guess.
    struct Piece: Sendable {
        let text: AttributedString
        let isFinal: Bool
    }

    /// `longForm`: the user may talk for a while (toggle mode), so no short-utterance tuning.
    func module(locale: Locale, longForm: Bool = false) -> any SpeechModule {
        switch self {
        case .speech:
            return SpeechTranscriber(
                locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults, .fastResults],
                attributeOptions: [.transcriptionConfidence])
        case .dictation:
            // Apple's progressiveShortDictation / progressiveLongDictation presets, plus confidence.
            return DictationTranscriber(
                locale: locale, contentHints: longForm ? [] : [.shortForm], transcriptionOptions: [.punctuation],
                reportingOptions: [.volatileResults, .frequentFinalization], attributeOptions: [.transcriptionConfidence])
        }
    }

    func supportedLocale(equivalentTo locale: Locale) async -> Locale? {
        switch self {
        case .speech: await SpeechTranscriber.supportedLocale(equivalentTo: locale)
        case .dictation: await DictationTranscriber.supportedLocale(equivalentTo: locale)
        }
    }

    var installedLocales: [Locale] {
        get async {
            switch self {
            case .speech: await SpeechTranscriber.installedLocales
            case .dictation: await DictationTranscriber.installedLocales
            }
        }
    }

    /// The module's results, whichever recognizer it is.
    static func results(of module: any SpeechModule) -> AsyncThrowingStream<Piece, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    if let transcriber = module as? SpeechTranscriber {
                        for try await result in transcriber.results {
                            continuation.yield(Piece(text: result.text, isFinal: result.isFinal))
                        }
                    } else if let transcriber = module as? DictationTranscriber {
                        for try await result in transcriber.results {
                            continuation.yield(Piece(text: result.text, isFinal: result.isFinal))
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
