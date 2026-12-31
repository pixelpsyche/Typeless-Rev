import AppKit
import CadenceCore
import Carbon
import Foundation

/// Headless end-to-end check of the embedded librime (`cadence_pinyin` + `cadence_eng`),
/// key translation, and bilingual typing rules. Run with `Cadence --selftest`.
enum SelfTest {
    static func run() -> Int32 {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("cadence-selftest-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }

        var failures = 0
        func check(_ name: String, _ ok: Bool, _ detail: String = "") {
            print("\(ok ? "PASS" : "FAIL")  \(name)\(detail.isEmpty ? "" : "  (\(detail))")")
            if !ok { failures += 1 }
        }

        let engine = RimeEngine.shared
        let started = Date()
        var config = RimeEngine.Configuration.app
        config.userDataDir = root.appendingPathComponent("Rime")
        config.logDir = root.appendingPathComponent("log")
        try? fm.createDirectory(at: config.userDataDir, withIntermediateDirectories: true)
        let legacy = config.userDataDir.appendingPathComponent("default.custom.yaml")
        try? "# managed-by: typeless-rev\npatch:\n  schema_list:\n    - schema: typeless_pinyin\n"
            .write(to: legacy, atomically: true, encoding: .utf8)
        engine.start(config)
        let deadline = Date().addingTimeInterval(300)
        while engine.state == .deploying, Date() < deadline {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05))
        }
        let deployTime = String(format: "%.1fs", Date().timeIntervalSince(started))
        check("engine deploys and becomes ready", engine.isReady, deployTime)
        guard engine.isReady else { return 1 }

        let migratedContents = try? String(contentsOf: legacy, encoding: .utf8)
        check("legacy managed default.custom.yaml is migrated to cadence",
            migratedContents?.contains("schema: cadence_pinyin") == true && SeedPolicy.isManaged(migratedContents ?? ""))

        let session = engine.createSession()
        check("session is created", session != 0)
        guard session != 0 else { return 1 }

        func type(_ text: String) {
            for character in text {
                guard
                    let key = KeyTranslator.keyDown(
                        keyCode: 0, charactersIgnoringModifiers: String(character), flags: [])
                else { continue }
                _ = engine.process(session, key: key)
            }
        }
        func press(keyCode: UInt16, _ characters: String, flags: NSEvent.ModifierFlags = []) -> Bool {
            let key = KeyTranslator.keyDown(
                keyCode: keyCode, characters: characters, charactersIgnoringModifiers: characters, flags: flags)!
            return engine.process(session, key: key)
        }
        func typeAndCommit(_ text: String) -> String {
            var committed = ""
            func collect() { if let out = engine.takeCommit(session) { committed += out } }
            for character in text {
                guard
                    let key = KeyTranslator.keyDown(
                        keyCode: 0, characters: String(character),
                        charactersIgnoringModifiers: String(character).lowercased(),
                        flags: character.isUppercase ? .shift : [])
                else { continue }
                _ = engine.process(session, key: key)
                collect()
            }
            if engine.composition(session) != nil {
                _ = press(keyCode: 36, "\r")
                collect()
            }
            return committed
        }

        // Basic pinyin composition & candidate count (7 per page).
        type("nihao")
        let composition = engine.composition(session)
        check("typing 'nihao' starts a composition", composition != nil, composition?.preedit ?? "none")
        let candidates = composition?.candidates.map(\.text) ?? []
        check("candidates include 你好", candidates.contains("你好"), candidates.prefix(7).joined(separator: " "))
        check("page size is 7", candidates.count == 7, "\(candidates.count)")
        check("candidates carry labels", composition?.candidates.first?.label == "1", composition?.candidates.first?.label ?? "none")

        // Paging with `=` and `-` while composing.
        let page0First = candidates.first
        _ = press(keyCode: 24, "=")
        let page1 = engine.composition(session)
        check("`=` pages down while composing", page1?.pageNo == 1 && page1?.candidates.first?.text != page0First,
            page1.map { "page \($0.pageNo)" } ?? "none")
        _ = press(keyCode: 27, "-")
        let backTo0 = engine.composition(session)
        check("`-` pages up while composing", backTo0?.pageNo == 0 && backTo0?.candidates.first?.text == page0First,
            backTo0.map { "page \($0.pageNo)" } ?? "none")

        // Selecting a candidate commits it.
        if let index = candidates.firstIndex(of: "你好") {
            check("selecting a candidate succeeds", engine.selectCandidateOnCurrentPage(session, index: index))
            check("selection commits 你好", engine.takeCommit(session) == "你好")
            let after = engine.composition(session)
            check("only suggestions remain after commit", after == nil || after?.isSuggestion == true,
                after?.preedit ?? "none")
        }

        // `-` and `=` when idle (even after suggestions) type themselves as ASCII.
        _ = press(keyCode: 27, "-")
        check("`-` commits literal `-` when idle", engine.takeCommit(session) == "-")
        _ = press(keyCode: 24, "=")
        check("`=` commits literal `=` when idle", engine.takeCommit(session) == "=")

        // Next-word suggestions behavior.
        func commitNihao() {
            _ = engine.takeCommit(session)
            type("nihao")
            _ = press(keyCode: 49, " ")
            _ = engine.takeCommit(session)
        }
        commitNihao()
        let suggestions = engine.composition(session)
        check("a commit brings next-word suggestions", suggestions?.isSuggestion == true && suggestions?.candidates.isEmpty == false,
            suggestions?.candidates.map(\.text).joined(separator: " ") ?? "none")
        if let first = suggestions?.candidates.first?.text {
            _ = press(keyCode: 18, "1")
            let picked = engine.takeCommit(session)
            check("1 picks the first suggestion", picked == first, picked ?? "none")
        }
        commitNihao()
        let spaceConsumed = press(keyCode: 49, " ")
        check("space dismisses suggestions and reaches the app", !spaceConsumed && engine.composition(session) == nil
            && engine.takeCommit(session) == nil)
        commitNihao()
        _ = press(keyCode: 43, ",")
        let comma = engine.takeCommit(session)
        check("punctuation dismisses suggestions, then types itself", comma == ",", comma ?? "none")
        commitNihao()
        check("escape dismisses suggestions", press(keyCode: 53, "\u{1b}") && engine.composition(session) == nil)
        commitNihao()
        type("ma")
        let typed = engine.composition(session)
        check("a letter starts the next pinyin", typed?.isSuggestion == false && typed?.preedit == "ma", typed?.preedit ?? "none")
        _ = press(keyCode: 53, "\u{1b}")
        commitNihao()
        check("flushing leaves no suggestions behind", engine.flushRawInput(session) == nil && engine.composition(session) == nil)

        // Modern Simplified Chinese vocabulary (rime-ice + cadence_modern), fuzzy pinyin, slip correction, syllable split.
        for (input, expected, topLimit) in [
            ("weixin", "微信", 2),
            ("zhifubao", "支付宝", 2),
            ("yuyinshibie", "语音识别", 2),
            ("shurufa", "输入法", 2),
            ("damoxing", "大模型", 2),
            ("jintiantianqizhenbucuo", "今天天气真不错", 2),
            ("xi'an", "西安", 2),
            ("zongguo", "中国", 1),
            ("cifan", "吃饭", 1),
            ("sihou", "时候", 1),
            ("pinguo", "苹果", 1),
            ("nihai", "你还", 1),
            ("women", "我们", 1),
            ("laoshi", "老师", 1),
            ("jintain", "今天", 3),
            ("zhonguo", "中国", 3),
        ] {
            type(input)
            let top = engine.composition(session)?.candidates.prefix(topLimit).map(\.text) ?? []
            check("'\(input)' offers \(expected)", top.contains(expected), top.joined(separator: " "))
            _ = press(keyCode: 53, "\u{1b}")
        }

        // Bilingual English words inside Chinese mode via cadence_eng.
        for (input, expected) in [("github", "GitHub"), ("claude", "Claude"), ("swift", "Swift")] {
            type(input)
            let cands = engine.composition(session)?.candidates.map(\.text) ?? []
            check("bilingual '\(input)' offers \(expected)", cands.contains(expected), cands.prefix(5).joined(separator: " "))
            _ = press(keyCode: 53, "\u{1b}")
        }

        // Space commits top candidate, Escape cancels, Backspace edits, Return commits raw.
        type("nihao")
        _ = press(keyCode: 49, " ")
        check("space commits the top candidate", engine.takeCommit(session) == "你好")

        type("ni")
        _ = press(keyCode: 53, "\u{1b}")
        check("escape cancels the composition", engine.composition(session) == nil && engine.takeCommit(session) == nil)

        type("nii")
        _ = press(keyCode: 51, "\u{7f}")
        check("backspace edits the input", engine.composition(session)?.preedit.contains("ni") == true)
        _ = press(keyCode: 53, "\u{1b}")

        type("ni")
        _ = press(keyCode: 36, "\r")
        let raw = engine.takeCommit(session)
        check("return commits the raw input", raw == "ni", raw ?? "none")

        // UnconvertedTail behavior: non-dictionary partial English words commit raw letters on Space;
        // real pinyin and matched English dictionary entries convert.
        for (input, isWord) in [("pinging", true), ("github", false), ("ping", false), ("nihao", false)] {
            type(input)
            let c = engine.composition(session)
            let letters = c.map {
                UnconvertedTail.spaceCommitsLetters(preedit: $0.preedit, selection: $0.selection, caret: $0.caret)
            }
            check("space on '\(input)' \(isWord ? "commits the letters" : "converts")", letters == isWord,
                c.map { "\($0.preedit), selection \($0.selection.location)+\($0.selection.length)" } ?? "none")
            _ = press(keyCode: 53, "\u{1b}")
        }

        // ASCII punctuation & no leaked full-width forms in top Chinese candidates.
        for (typed, expected) in [("nihao,", "你好,"), ("nihao.", "你好."), ("nihao?", "你好?"), ("nihao!", "你好!")] {
            let out = typeAndCommit(typed)
            check("typing \(typed) commits \(expected)", out == expected, out)
        }
        check("a lone punctuation key commits its ASCII form", typeAndCommit(",.?!;:()\"'") == ",.?!;:()\"'")

        let fullWidth = Set("，。？！；：（）、“”‘’《》〈〉「」『』【】〔〕—…～·")
        var leaked: [String] = []
        for input in ["nihao", "zhongguo", "ma", "shi", "de", "wo", "women", "xiexie", "a", "ni"] {
            type(input)
            if let top = engine.composition(session)?.candidates.first {
                let isHan = top.text.unicodeScalars.allSatisfy { $0.properties.isIdeographic }
                if !isHan || top.text.contains(where: { fullWidth.contains($0) }) {
                    leaked.append("\(input): \(top.text)")
                }
            }
            _ = press(keyCode: 53, "\u{1b}")
        }
        check("top Chinese candidates are Han characters only", leaked.isEmpty, leaked.prefix(5).joined(separator: ", "))

        let words = typeAndCommit("Hello")
        check("a capital letter starts a literal run", words == "Hello", words)

        // Focus loss flush.
        type("nihao")
        let flushed = engine.flushRawInput(session)
        check("focus loss flushes raw input", flushed == "nihao", flushed ?? "none")
        check("composition is cleared after flush", engine.composition(session) == nil)

        // Redeploy check.
        let redeployStarted = Date()
        engine.redeploy()
        check("redeploy starts a deployment", engine.state == .deploying)
        let redeployDeadline = Date().addingTimeInterval(300)
        while engine.state == .deploying, Date() < redeployDeadline {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05))
        }
        check("redeploy finishes and engine is ready", engine.isReady,
            String(format: "%.1fs", Date().timeIntervalSince(redeployStarted)))
        check("sessions from before redeploy are stale", !engine.hasSession(session))

        let fresh = engine.createSession()
        for character in "nihao" {
            if let key = KeyTranslator.keyDown(keyCode: 0, charactersIgnoringModifiers: String(character), flags: []) {
                _ = engine.process(fresh, key: key)
            }
        }
        check("typing works after redeploy", engine.composition(fresh)?.candidates.map(\.text).contains("你好") == true)
        engine.destroySession(fresh)

        // Shifted punctuation under ABC override.
        do {
            let shifted = engine.createSession()
            defer { engine.destroySession(shifted) }
            var committed = ""
            for character in "nihao" {
                if let key = KeyTranslator.keyDown(keyCode: 0, charactersIgnoringModifiers: String(character), flags: []) {
                    _ = engine.process(shifted, key: key)
                }
            }
            for (code, base, typed) in [(UInt16(44), "/", "?"), (41, ";", ":"), (18, "1", "!")] {
                let key = KeyTranslator.keyDown(
                    keyCode: code, characters: typed, charactersIgnoringModifiers: base, flags: .shift)!
                _ = engine.process(shifted, key: key)
                if let out = engine.takeCommit(shifted) { committed += out }
            }
            check("Shift+/ ; 1 after nihao commit 你好?:!", committed == "你好?:!", committed)
        }

        // Secure input detection.
        check("secure input is off to begin with", !SecureInput.isActive)
        EnableSecureEventInput()
        check("secure input is detected", SecureInput.isActive)
        DisableSecureEventInput()
        check("secure input ends when released", !SecureInput.isActive)

        engine.finalize()
        print(failures == 0 ? "\nall checks passed" : "\n\(failures) check(s) failed")
        return failures == 0 ? 0 : 1
    }
}
