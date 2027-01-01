import Speech

/// Apple's on-device `SpeechTranscriber` recognizer.
enum SpeechModel {
    /// One part of the transcript: final text is permanent, volatile text is the current guess.
    struct Piece: Sendable {
        let text: AttributedString
        let isFinal: Bool
    }

    static func module(locale: Locale) -> SpeechTranscriber {
        SpeechTranscriber(
            locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults, .fastResults],
            attributeOptions: [.transcriptionConfidence])
    }

    static func supportedLocale(equivalentTo locale: Locale) async -> Locale? {
        await SpeechTranscriber.supportedLocale(equivalentTo: locale)
    }

    static var installedLocales: [Locale] {
        get async {
            await SpeechTranscriber.installedLocales
        }
    }

    static func results(of module: SpeechTranscriber) -> AsyncThrowingStream<Piece, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await result in module.results {
                        continuation.yield(Piece(text: result.text, isFinal: result.isFinal))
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
