import AppKit
import CadenceCore
import Carbon
import Darwin
import Foundation

/// Headless end-to-end check of the embedded librime (`cadence_pinyin` + `cadence_eng`),
/// octagram language model, Simplified Chinese predictions, Lua filters, opt-in fuzzy pinyin,
/// key translation, memory footprint, and keystroke latency. Run with `Cadence --selftest`.
enum SelfTest {
    private static func memoryUsageMB() -> (physFootprint: Double, resident: Double) {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let kr: kern_return_t = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), intPtr, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return (0, 0) }
        let mb = 1024.0 * 1024.0
        return (Double(info.phys_footprint) / mb, Double(info.resident_size) / mb)
    }

    private static func waitForDeploy(_ engine: RimeEngine, timeout: TimeInterval = 300) {
        let deadline = Date().addingTimeInterval(timeout)
        while engine.state == .deploying, Date() < deadline {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05))
        }
    }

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
        engine.start(config, preferences: .default)
        waitForDeploy(engine)
        let deployTime = String(format: "%.2fs", Date().timeIntervalSince(started))
        check("engine deploys and becomes ready", engine.isReady, deployTime)
        guard engine.isReady else { return 1 }

        let migratedContents = try? String(contentsOf: legacy, encoding: .utf8)
        check("legacy managed default.custom.yaml is migrated to cadence",
            migratedContents?.contains("schema: cadence_pinyin") == true && SeedPolicy.isManaged(migratedContents ?? ""))

        let session = engine.createSession()
        check("session is created", session != 0)
        guard session != 0 else { return 1 }

        func type(_ text: String, in targetSession: UInt = session) {
            for character in text {
                guard
                    let key = KeyTranslator.keyDown(
                        keyCode: 0, charactersIgnoringModifiers: String(character), flags: [])
                else { continue }
                _ = engine.process(targetSession, key: key)
            }
        }
        func press(
            keyCode: UInt16, _ characters: String, flags: NSEvent.ModifierFlags = [], in targetSession: UInt = session
        ) -> Bool {
            let key = KeyTranslator.keyDown(
                keyCode: keyCode, characters: characters, charactersIgnoringModifiers: characters, flags: flags)!
            return engine.process(targetSession, key: key)
        }
        func typeAndCommit(_ text: String, in targetSession: UInt = session) -> String {
            var committed = ""
            func collect() { if let out = engine.takeCommit(targetSession) { committed += out } }
            for character in text {
                guard
                    let key = KeyTranslator.keyDown(
                        keyCode: 0, characters: String(character),
                        charactersIgnoringModifiers: String(character).lowercased(),
                        flags: character.isUppercase ? .shift : [])
                else { continue }
                _ = engine.process(targetSession, key: key)
                collect()
            }
            if engine.composition(targetSession) != nil {
                _ = press(keyCode: 36, "\r", in: targetSession)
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

        // `-` and `=` when idle type themselves as ASCII.
        _ = press(keyCode: 27, "-")
        check("`-` commits literal `-` when idle", engine.takeCommit(session) == "-")
        _ = press(keyCode: 24, "=")
        check("`=` commits literal `=` when idle", engine.takeCommit(session) == "=")

        // Upgraded Simplified Chinese next-word suggestions (`predict-zhs.db` from rime-predict-zh).
        func commitWord(_ pinyin: String, expected: String) -> [String] {
            _ = engine.takeCommit(session)
            type(pinyin)
            let cands = engine.composition(session)?.candidates.map(\.text) ?? []
            if let idx = cands.firstIndex(of: expected) {
                _ = engine.selectCandidateOnCurrentPage(session, index: idx)
            } else {
                _ = press(keyCode: 49, " ")
            }
            _ = engine.takeCommit(session)
            let after = engine.composition(session)
            return after?.isSuggestion == true ? (after?.candidates.map(\.text) ?? []) : []
        }

        for (pinyin, char, expectedNext) in [
            ("wo", "我", "们"),
            ("wen", "问", "题"),
            ("jin", "今", "天"),
            ("kai", "开", "始"),
            ("dai", "代", "码"),
            ("zhong", "中", "国"),
        ] {
            let next = commitWord(pinyin, expected: char)
            check("predict-zhs after '\(char)' offers \(expectedNext)", next.contains(expectedNext),
                next.prefix(6).joined(separator: " "))
            _ = press(keyCode: 53, "\u{1b}")
        }

        // Verify SuggestionKeys UX on active suggestions (using "wo" -> "我" -> "们 ...").
        let woSuggestions = commitWord("wo", expected: "我")
        check("commit brings Simplified suggestions with no Traditional leakage",
            !woSuggestions.isEmpty && !woSuggestions.contains("嗎") && !woSuggestions.contains("說"),
            woSuggestions.joined(separator: " "))
        if let first = woSuggestions.first {
            _ = press(keyCode: 18, "1")
            let picked = engine.takeCommit(session)
            check("1 picks the first suggestion", picked == first, picked ?? "none")
        }
        _ = commitWord("wo", expected: "我")
        let spaceConsumed = press(keyCode: 49, " ")
        check("space dismisses suggestions and reaches the app", !spaceConsumed && engine.composition(session) == nil
            && engine.takeCommit(session) == nil)
        _ = commitWord("wo", expected: "我")
        _ = press(keyCode: 43, ",")
        let comma = engine.takeCommit(session)
        check("punctuation dismisses suggestions, then types itself", comma == ",", comma ?? "none")
        _ = commitWord("wo", expected: "我")
        check("escape dismisses suggestions", press(keyCode: 53, "\u{1b}") && engine.composition(session) == nil)
        _ = commitWord("wo", expected: "我")
        type("ma")
        let typed = engine.composition(session)
        check("a letter starts the next pinyin", typed?.isSuggestion == false && typed?.preedit == "ma", typed?.preedit ?? "none")
        _ = press(keyCode: 53, "\u{1b}")
        _ = commitWord("wo", expected: "我")
        check("flushing leaves no suggestions behind", engine.flushRawInput(session) == nil && engine.composition(session) == nil)

        // Live zero-redeploy prediction toggle via `setPredictionEnabled`.
        engine.setPredictionEnabled(false)
        let suppressed = commitWord("wo", expected: "我")
        check("disabling predictions suppresses suggestions without redeploy", suppressed.isEmpty,
            suppressed.joined(separator: " "))
        engine.setPredictionEnabled(true)
        let restored = commitWord("wo", expected: "我")
        check("re-enabling predictions restores suggestions immediately", restored.contains("们"),
            restored.joined(separator: " "))
        _ = press(keyCode: 53, "\u{1b}")

        // Octagram contextual suggestion check: after committing "我", "laoshi" contextualizes to "老是".
        type("laoshi")
        let contextualLaoshi = engine.composition(session)?.candidates.first?.text ?? ""
        check("octagram contextual_suggestions ranks 老是 after '我'", contextualLaoshi == "老是", contextualLaoshi)
        _ = press(keyCode: 53, "\u{1b}")

        // Fresh session for standalone octagram long-sentence benchmark & vocabulary checks
        // (avoids prior commit_history from prediction tests biasing unrelated sentences).
        let benchSession = engine.createSession()

        let octagramSentences: [(String, String)] = [
            ("jintiantianqizhenbucuo", "今天天气真不错"),
            ("womingtianyaoqubeijingchuchai", "我明天要去北京出差"),
            ("zhegewentixuyaorenzhenkaolv", "这个问题需要认真考虑"),
            ("rengongzhinengzhengzaigaibianshijie", "人工智能正在改变世界"),
            ("zheduandaimadexingnengkeyijinyibuyouhua", "这段代码的性能可以进一步优化"),
            ("xianzaishijianhaihenchongyu", "现在时间还很充裕"),
            ("bixuyaobaozhengshujudeanquan", "必须要保证数据的安全"),
            ("keyibangwokanxiama", "可以帮我看下吗"),
            ("zheshiwozuijinkanguozuihaodedianying", "这是我最近看过最好的电影"),
            ("mingtianshangwushidiankaihuitaolun", "明天上午十点开会讨论"),
            ("woyijingbadaimatijiaodaocangkule", "我已经把代码提交到仓库了"),
            ("yijingdaolezuihouyibu", "已经到了最后一步"),
            ("qingshaodengyixiawomashanggeinihuifu", "请稍等一下我马上给你回复"),
            ("womenxuyaoduiyixiazuijindeshuju", "我们需要对一下最近的数据"),
            ("yijuliangde", "一举两得"),
        ]
        var octagramHits = 0
        var octagramMisses: [String] = []
        var totalKeys = 0
        let benchStarted = CFAbsoluteTimeGetCurrent()
        for (py, expected) in octagramSentences {
            type(py, in: benchSession)
            totalKeys += py.count
            let top = engine.composition(benchSession)?.candidates.first?.text ?? ""
            if top == expected {
                octagramHits += 1
            } else {
                octagramMisses.append("\(expected)→\(top)")
            }
            _ = press(keyCode: 53, "\u{1b}", in: benchSession)
        }
        let elapsedMs = (CFAbsoluteTimeGetCurrent() - benchStarted) * 1000.0
        let avgKeyMs = elapsedMs / Double(max(1, totalKeys))
        check("octagram long sentences hit >= 90% top-1", octagramHits * 10 >= octagramSentences.count * 9,
            "\(octagramHits)/\(octagramSentences.count)" + (octagramMisses.isEmpty ? "" : " misses: \(octagramMisses.joined(separator: ", "))"))
        check("average keystroke latency < 2.0 ms", avgKeyMs < 2.0,
            String(format: "%.3f ms/key across %d keys", avgKeyMs, totalKeys))

        // Modern Simplified Chinese vocabulary (rime-ice 8105+base + cadence_modern), slip correction, syllable split.
        for (input, expected, topLimit) in [
            ("weixin", "微信", 2),
            ("zhifubao", "支付宝", 2),
            ("yuyinshibie", "语音识别", 2),
            ("shurufa", "输入法", 2),
            ("damoxing", "大模型", 2),
            ("zhinengti", "智能体", 2),
            ("duomotai", "多模态", 2),
            ("xiangliangshujuku", "向量数据库", 2),
            ("xi'an", "西安", 2),
            ("women", "我们", 1),
            ("laoshi", "老师", 1),
            ("jintain", "今天", 3),
            ("zhonguo", "中国", 3),
        ] {
            type(input, in: benchSession)
            let top = engine.composition(benchSession)?.candidates.prefix(topLimit).map(\.text) ?? []
            check("'\(input)' offers \(expected)", top.contains(expected), top.joined(separator: " "))
            _ = press(keyCode: 53, "\u{1b}", in: benchSession)
        }

        // Lua filters: long_word_filter promotes multi-char words onto page 1,
        // reduce_english_filter prevents short English words from hijacking Chinese #1.
        type("xian", in: benchSession)
        let xianCands = engine.composition(benchSession)?.candidates.map(\.text) ?? []
        check("long_word_filter promotes 西安 onto page 1 for 'xian'", xianCands.contains("西安"),
            xianCands.joined(separator: " "))
        _ = press(keyCode: 53, "\u{1b}", in: benchSession)

        for shortWord in ["cat", "rug", "net", "log"] {
            type(shortWord, in: benchSession)
            let first = engine.composition(benchSession)?.candidates.first?.text ?? ""
            let isChineseFirst = !first.isEmpty && first.unicodeScalars.allSatisfy { !$0.isASCII }
            check("reduce_english_filter keeps Chinese #1 for '\(shortWord)'", isChineseFirst,
                engine.composition(benchSession)?.candidates.prefix(3).map(\.text).joined(separator: " ") ?? "none")
            _ = press(keyCode: 53, "\u{1b}", in: benchSession)
        }

        // Exact pinyin default (fuzzy OFF): zongguo should NOT force 中国 to #1.
        type("zongguo", in: benchSession)
        let exactZongguo = engine.composition(benchSession)?.candidates.first?.text ?? ""
        check("exact pinyin (fuzzy OFF) does not match 'zongguo' as 中国 at #1", exactZongguo != "中国", exactZongguo)
        _ = press(keyCode: 53, "\u{1b}", in: benchSession)
        engine.destroySession(benchSession)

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

        // Report process memory after full realistic typing workload.
        let mem = memoryUsageMB()
        check("process phys_footprint is healthy (< 60 MB)", mem.physFootprint > 0 && mem.physFootprint < 60.0,
            String(format: "phys_footprint=%.2f MB, resident=%.2f MB", mem.physFootprint, mem.resident))

        // Opt-in Fuzzy Pinyin toggle + redeploy roundtrip check.
        let fuzzyStarted = Date()
        let wroteFuzzy = engine.syncFuzzyPinyin(true, redeployIfChanged: true)
        check("enabling fuzzy pinyin updates managed patch and starts redeploy", wroteFuzzy && engine.state == .deploying)
        waitForDeploy(engine)
        check("fuzzy redeploy finishes and engine is ready", engine.isReady,
            String(format: "%.2fs", Date().timeIntervalSince(fuzzyStarted)))
        check("sessions from before redeploy are stale", !engine.hasSession(session))

        let fuzzySession = engine.createSession()
        for (input, expected) in [("zongguo", "中国"), ("cifan", "吃饭"), ("sihou", "时候"), ("pinguo", "苹果")] {
            type(input, in: fuzzySession)
            let top = engine.composition(fuzzySession)?.candidates.prefix(2).map(\.text) ?? []
            check("fuzzy ON: '\(input)' offers \(expected)", top.contains(expected), top.joined(separator: " "))
            _ = press(keyCode: 53, "\u{1b}", in: fuzzySession)
        }
        engine.destroySession(fuzzySession)

        // Toggle Fuzzy Pinyin back OFF and verify exact match is restored.
        let removedFuzzy = engine.syncFuzzyPinyin(false, redeployIfChanged: true)
        check("disabling fuzzy pinyin removes managed patch and starts redeploy", removedFuzzy && engine.state == .deploying)
        waitForDeploy(engine)
        check("exact-pinyin redeploy finishes cleanly", engine.isReady)

        let fresh = engine.createSession()
        type("zongguo", in: fresh)
        let restoredZongguo = engine.composition(fresh)?.candidates.first?.text ?? ""
        check("fuzzy OFF restored: 'zongguo' no longer maps to 中国 at #1", restoredZongguo != "中国", restoredZongguo)
        _ = press(keyCode: 53, "\u{1b}", in: fresh)
        type("nihao", in: fresh)
        check("typing works after redeploy", engine.composition(fresh)?.candidates.map(\.text).contains("你好") == true)
        engine.destroySession(fresh)

        // Shifted punctuation under ABC override.
        do {
            let shifted = engine.createSession()
            defer { engine.destroySession(shifted) }
            var committed = ""
            type("nihao", in: shifted)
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

        // Verify zero Rime ERROR/FATAL logs during the entire run (modules, octagram, lua, predict).
        let logFiles = (try? fm.contentsOfDirectory(at: config.logDir, includingPropertiesForKeys: nil)) ?? []
        var rimeErrors: [String] = []
        for file in logFiles where file.lastPathComponent.contains("ERROR") || file.lastPathComponent.contains("FATAL") {
            let body = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
            for line in body.split(separator: "\n") where line.hasPrefix("E") || line.hasPrefix("F") {
                rimeErrors.append(String(line))
            }
        }
        check("zero Rime ERROR/FATAL log entries", rimeErrors.isEmpty, rimeErrors.prefix(3).joined(separator: " | "))

        engine.finalize()
        print(failures == 0 ? "\nall checks passed" : "\n\(failures) check(s) failed")
        return failures == 0 ? 0 : 1
    }
}
