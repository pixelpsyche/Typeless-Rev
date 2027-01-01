import AVFoundation
import CadenceCore
import Foundation

/// Headless check of the speech pipeline. Synthesizes phrases with `say`, streams through
/// `VoiceSession`, and verifies fixed locales plus dual-track auto-detect on Apple models.
/// Run with `Cadence --selftest-speech`.
enum SpeechSelfTest {
    private struct Case {
        let locale: String
        let voice: String
        let phrase: String
        let expected: [String]
        var language: SpeechLanguage { locale.hasPrefix("zh") ? .chinese : .english }
    }

    private static let mixed = Case(
        locale: "zh-CN", voice: "Tingting", phrase: "我今天要去 Costco 买一些 milk 和 eggs，然后回家写代码。",
        expected: ["今天", "代码"])

    private static let accentedEnglish = Case(
        locale: "en-US", voice: "Tingting", phrase: "I want to open settings and check for updates",
        expected: ["open", "updates"])

    private static let shortEnglish = Case(
        locale: "en-US", voice: "Samantha", phrase: "Continue please",
        expected: ["continue", "please"])

    private static let cases = [
        Case(locale: "en-US", voice: "Samantha", phrase: "Hello world. This is a speech test.",
            expected: ["hello", "speech test"]),
        Case(locale: "zh-CN", voice: "Tingting", phrase: "你好，世界。这是一个语音测试。",
            expected: ["你好", "语音"]),
    ]

    static func run() -> Int32 {
        var failures = 0
        func check(_ name: String, _ ok: Bool, _ detail: String = "") {
            print("\(ok ? "PASS" : "FAIL")  \(name)\(detail.isEmpty ? "" : "  (\(detail))")")
            if !ok { failures += 1 }
        }
        func spin(timeout: TimeInterval, until done: () -> Bool) -> Bool {
            let deadline = Date().addingTimeInterval(timeout)
            while !done(), Date() < deadline {
                RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05))
            }
            return done()
        }
        func runSync<T: Sendable>(_ work: @escaping @Sendable () async -> T) -> T {
            var output: T?
            Task { output = await work() }
            _ = spin(timeout: 30) { output != nil }
            return output!
        }

        let installTimeout = TimeInterval(ProcessInfo.processInfo.environment["CADENCE_SPEECH_INSTALL_TIMEOUT"] ?? "") ?? 45
        var comparison: [String] = []
        var dictationCompleted = false

        for model in [SpeechModel.dictation, .speech] {
            var installedLocales: Set<String> = []
            var autoRan = false

            for testCase in cases {
                let locale = Locale(identifier: testCase.locale)
                let tag = "\(model) \(testCase.locale)"

                var started = Date()
                let alreadyInstalled = runSync {
                    await VoiceAssets.areInstalled(locales: [locale], model: model)
                }
                if alreadyInstalled {
                    check("\(tag): speech data is installed", true, "0.0s")
                } else {
                    var installResult: Result<Void, VoiceError>?
                    VoiceAssets.install(locale: locale, model: model) { installResult = $0 }
                    let finished = spin(timeout: installTimeout) { installResult != nil }
                    if !finished {
                        print("SKIP  \(tag): speech asset download stalled (metered/constrained network?)")
                        continue
                    }
                    guard case .success = installResult else {
                        check("\(tag): speech data is installed", false, installResult.map { "\($0)" } ?? "failed")
                        continue
                    }
                    check("\(tag): speech data is installed", true, String(format: "%.1fs", Date().timeIntervalSince(started)))
                }
                installedLocales.insert(testCase.locale)

                let audio = FileManager.default.temporaryDirectory
                    .appendingPathComponent("cadence-speech-\(UUID().uuidString).aiff")
                defer { try? FileManager.default.removeItem(at: audio) }
                let say = Process()
                say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
                say.arguments = ["-v", testCase.voice, "-o", audio.path, testCase.phrase]
                try? say.run()
                say.waitUntilExit()
                let synthesized = say.terminationStatus == 0 && FileManager.default.fileExists(atPath: audio.path)
                check("\(tag): say produced an audio file", synthesized)
                guard synthesized else { continue }

                var finalText: String?
                var failure: VoiceError?
                var partials = 0
                var firstText: TimeInterval?
                let session = VoiceSession(locale: locale, model: model, feed: FileFeed(url: audio))
                session.onText = { text in
                    partials += 1
                    if firstText == nil, !text.isEmpty { firstText = Date().timeIntervalSince(started) }
                }
                session.onFinish = { finalText = $0 }
                session.onFailure = { failure = $0 }
                started = Date()
                session.start()
                session.finish()
                _ = spin(timeout: 90) { finalText != nil || failure != nil }
                let elapsed = String(format: "%.1fs", Date().timeIntervalSince(started))
                check("\(tag): session finishes without error", failure == nil && finalText != nil, failure?.message ?? elapsed)
                let lowered = finalText?.lowercased() ?? ""
                check("\(tag): transcript contains spoken words", testCase.expected.allSatisfy(lowered.contains),
                    finalText ?? "none")
                check("\(tag): text updates arrived while transcribing", partials > 0, "\(partials) updates")
                comparison.append(
                    String(format: "%@  first text %.2fs, final %@  %@", tag, firstText ?? -1, elapsed, finalText ?? "none"))

                var spoke = false
                let cancelled = VoiceSession(locale: locale, model: model, feed: FileFeed(url: audio))
                cancelled.onText = { _ in spoke = true }
                cancelled.onFinish = { _ in spoke = true }
                cancelled.onFailure = { _ in spoke = true }
                cancelled.start()
                cancelled.cancel()
                _ = spin(timeout: 3) { spoke }
                check("\(tag): cancelled session delivers nothing", !spoke)

                var tapped: String?
                let tap = VoiceSession(locale: locale, model: model, feed: SilentLiveFeed())
                tap.onFinish = { tapped = $0 }
                let tapStarted = Date()
                tap.start()
                tap.finish()
                _ = spin(timeout: 3) { tapped != nil }
                let tapTime = Date().timeIntervalSince(tapStarted)
                check("\(tag): quick tap ends at once with no text", tapped == "" && tapTime < 0.5,
                    String(format: "%.2fs", tapTime))
            }

            if installedLocales.isSuperset(of: cases.map(\.locale)) {
                autoRan = true
                for testCase in cases + [mixed, accentedEnglish, shortEnglish] {
                    let audio = FileManager.default.temporaryDirectory
                        .appendingPathComponent("cadence-speech-\(UUID().uuidString).aiff")
                    defer { try? FileManager.default.removeItem(at: audio) }
                    let say = Process()
                    say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
                    say.arguments = ["-v", testCase.voice, "-o", audio.path, testCase.phrase]
                    try? say.run()
                    say.waitUntilExit()

                    let wrongHint: SpeechLanguage = testCase.language == .english ? .chinese : .english
                    let name: String =
                        switch testCase.phrase {
                        case mixed.phrase: "mixed"
                        case accentedEnglish.phrase: "en-accent"
                        case shortEnglish.phrase: "en-short"
                        default: testCase.locale
                        }
                    var finalText: String?
                    var failure: VoiceError?
                    let session = VoiceSession(recognition: .auto(hint: wrongHint), model: model, feed: FileFeed(url: audio))
                    session.onFinish = { finalText = $0 }
                    session.onFailure = { failure = $0 }
                    let started = Date()
                    session.start()
                    session.finish()
                    _ = spin(timeout: 90) { finalText != nil || failure != nil }
                    let elapsed = String(format: "%.2fs", Date().timeIntervalSince(started))
                    let confidences = session.confidences.map { $0.map { String(format: "%.2f", $0) } ?? "-" }
                    check("auto \(model) \(name): finishes without error", failure == nil && finalText != nil, failure?.message ?? elapsed)
                    check("auto \(model) \(name): detects \(testCase.language)", session.detectedLanguage == testCase.language,
                        "en \(confidences[0]) / zh \(confidences[1]), \(session.detectedLanguage.map { "\($0)" } ?? "none")")
                    let lowered = finalText?.lowercased() ?? ""
                    check("auto \(model) \(name): transcript contains spoken words", testCase.expected.allSatisfy(lowered.contains),
                        finalText ?? "none")
                    if testCase.language == .english, let finalText {
                        check("auto \(model) \(name): no stray Chinese in English transcript",
                            LanguagePicker.hanCharacterCount(finalText) == 0, finalText)
                    }
                }
            } else {
                print("SKIP  auto \(model): skipped because speech asset is not installed")
            }

            if model == .dictation {
                dictationCompleted = autoRan
            }
        }

        check("default dictation model completed fixed and auto checks", dictationCompleted)

        print("\nA/B, same audio through each model:")
        comparison.forEach { print("  \($0)") }
        print(failures == 0 ? "\nall checks passed" : "\n\(failures) check(s) failed")
        return failures == 0 ? 0 : 1
    }
}

private final class SilentLiveFeed: AudioFeed {
    var onLevel: ((Float) -> Void)?
    let isLive = true
    func start() async throws {}
    func connect(target: AVAudioFormat, yield: @escaping (AVAudioPCMBuffer) -> Void) async throws {}
    func stop() {}
}
