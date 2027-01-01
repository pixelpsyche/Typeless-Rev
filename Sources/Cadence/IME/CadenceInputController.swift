import CadenceCore
import Cocoa
import InputMethodKit

/// One instance per client text field. Rime sessions are per controller; the engine, mode memory,
/// candidate panel, and voice HUD are shared.
@objc(CadenceInputController)
final class CadenceInputController: IMKInputController {
    private static let notFound = NSRange(location: NSNotFound, length: NSNotFound)
    private static let spaceKeyCode: UInt16 = 49
    private static let escapeKeyCode: UInt16 = 53
    private static let backspaceKeyCode: UInt16 = 51
    private static let returnKeyCode: UInt16 = 36
    private static let keypadEnterKeyCode: UInt16 = 76
    private static let tabKeyCode: UInt16 = 48

    private static var modeMemory = ModeMemory()
    private static weak var activeController: CadenceInputController?

    private let engine = RimeEngine.shared
    private var session: UInt = 0
    private var hasMarkedText = false
    private var mode = InputMode.english
    private var focus = FocusBounce()
    private var shiftTap = ShiftTapDetector(side: VoiceSettings.modeSwitchKey.shiftSide ?? .left)
    private var inlineEnglish = InlineEnglishRun()
    private var bilingualPunctuation = BilingualPunctuation()
    private var lastCommittedChar: Character?

    private var pushToTalk = PushToTalkDetector(key: VoiceSettings.pushToTalkKey)
    private var modifierTap = ModifierTap()
    private var voiceToggled = false
    private var voice: VoiceSession?
    private var voiceReleased = false
    /// Shift held when the key was released: commit raw transcript and skip refinement.
    private var skipRefine = false
    private var pendingRefine: PendingRefine?
    private var dictation: DictationContext?
    private var recent = RecentCommit()
    private var toggleObserver: NSObjectProtocol?

    private struct PendingRefine {
        enum Engine {
            case localMLX
            case externalCLI
        }

        let id: UUID
        let engine: Engine
        let raw: String
        let context: DictationContext?
    }

    private static func cancelPendingRefine(_ pending: PendingRefine) {
        switch pending.engine {
        case .localMLX: MLXRefiner.shared.cancel(id: pending.id)
        case .externalCLI: AgentRefiner.shared.cancel(id: pending.id)
        }
    }

    override init!(server: IMKServer!, delegate: Any!, client inputClient: Any!) {
        super.init(server: server, delegate: delegate, client: inputClient)
        toggleObserver = NotificationCenter.default.addObserver(
            forName: .toggleInputModeRequested, object: nil, queue: .main
        ) { [weak self] _ in
            guard let self, Self.activeController === self, let client = self.client() else { return }
            _ = self.switchMode(client: client)
        }
    }

    deinit {
        if let toggleObserver { NotificationCenter.default.removeObserver(toggleObserver) }
        engine.destroySession(session)
        if let voice {
            DispatchQueue.main.async { voice.cancel() }
        }
        if let pendingRefine {
            Self.cancelPendingRefine(pendingRefine)
        }
    }

    // MARK: - IMKInputController

    override func recognizedEvents(_ sender: Any!) -> Int {
        Int(NSEvent.EventTypeMask([.keyDown, .keyUp, .flagsChanged]).rawValue)
    }

    private var tag: String { String(UInt(bitPattern: ObjectIdentifier(self).hashValue) & 0xFFFF, radix: 16) }

    override func activateServer(_ sender: Any!) {
        Self.activeController = self
        let bundleID = (sender as? IMKTextInput)?.bundleIdentifier()
        Log.ime.info(
            "activate \(self.tag, privacy: .public) in \(bundleID ?? "?", privacy: .public), mode was \(String(describing: self.mode), privacy: .public)")

        let initial = Self.modeMemory.initialMode(
            for: bundleID,
            policy: VoiceSettings.modeMemoryPolicy,
            currentControllerMode: mode,
            focusBounce: &focus,
            at: ProcessInfo.processInfo.systemUptime)

        if SecureInput.isActive {
            mode = .english
        } else if initial == .chinese && engine.isReady && ensureSession() {
            mode = .chinese
        } else {
            mode = .english
        }

        inlineEnglish.reset()
        bilingualPunctuation.reset()
        lastCommittedChar = nil
        InputStatus.mode = mode
        applyKeyboard(client: sender as? IMKTextInput)
        pushToTalk = PushToTalkDetector(key: VoiceSettings.pushToTalkKey)
        modifierTap = ModifierTap()
        syncShiftTapSide()
        shiftTap.reset()
    }

    override func deactivateServer(_ sender: Any!) {
        if Self.activeController === self { Self.activeController = nil }
        Log.ime.info("deactivate \(self.tag, privacy: .public), mode \(String(describing: self.mode), privacy: .public)")
        focus.deactivated(at: ProcessInfo.processInfo.systemUptime)
        pushToTalk.reset()
        modifierTap = ModifierTap()
        shiftTap.reset()
        inlineEnglish.reset()
        lastCommittedChar = nil
        commitComposition(sender)
        recent.invalidate()
        CandidatePanel.shared.hide()
    }

    override func commitComposition(_ sender: Any!) {
        if let pending = pendingRefine {
            Self.cancelPendingRefine(pending)
            pendingRefine = nil
            setVoiceIdle()
            if let client = sender as? IMKTextInput {
                insertVoiceText(pending.raw, context: pending.context, client: client)
            }
            return
        }
        if voice != nil {
            cancelVoice(client: sender as? IMKTextInput)
            return
        }
        guard engine.hasSession(session), let client = sender as? IMKTextInput else { return }
        if let raw = engine.flushRawInput(session) {
            client.insertText(raw, replacementRange: Self.notFound)
            hasMarkedText = false
        }
        syncUI(client: client)
    }

    override func handle(_ event: NSEvent!, client sender: Any!) -> Bool {
        guard let event, let client = sender as? IMKTextInput else { return false }
        if let handled = handleVoice(event, client: client) { return handled }

        if event.type == .keyDown {
            recent.invalidate()
            shiftTap.interrupt()
        }

        if event.type == .flagsChanged {
            if event.keyCode == InputMode.switchKeyCode {
                shiftTap.interrupt()
                if VoiceSettings.modeSwitchKey.usesCapsLock {
                    modeKeyPressed(flags: event.modifierFlags)
                }
            } else if let side = VoiceSettings.modeSwitchKey.shiftSide {
                if shiftTap.side != side { shiftTap = ShiftTapDetector(side: side) }
                if shiftTap.flagsChanged(keyCode: event.keyCode, flags: event.modifierFlags, at: event.timestamp),
                    voice == nil, pendingRefine == nil, !SecureInput.isActive
                {
                    _ = switchMode(client: client)
                }
            }
            return false
        }

        if event.type == .keyDown {
            Log.ime.debug("key in \(String(describing: self.mode), privacy: .public) by \(self.tag, privacy: .public)")
        }

        // When Caps Lock acts as 中/英, English mode fixes letter casing against the real lock state.
        if event.type == .keyDown, mode == .english, !SecureInput.isActive,
            VoiceSettings.modeSwitchKey.usesCapsLock,
            let text = CapsLockGuard.shared.englishText(event.characters, flags: event.modifierFlags)
        {
            client.insertText(text, replacementRange: Self.notFound)
            return true
        }

        guard mode == .chinese, event.type == .keyDown, !SecureInput.isActive else { return false }
        guard engine.isReady, ensureSession() else {
            if engine.state == .deploying {
                CandidatePanel.shared.presentTip("Deploying Rime…", anchor: caretRect(client))
            }
            return false
        }

        // Command shortcuts belong to the host app.
        if event.modifierFlags.contains(.command) {
            inlineEnglish.reset()
            lastCommittedChar = nil
            if engine.dismissSuggestions(session) {
                syncUI(client: client)
            }
            return false
        }

        // Active inline English word/identifier (initiated by Shift+letter).
        if inlineEnglish.isActive {
            if inlineEnglish.handleKeyDown(
                keyCode: event.keyCode, characters: event.characters, flags: event.modifierFlags)
            {
                if event.keyCode == Self.backspaceKeyCode {
                    lastCommittedChar = nil
                    return false
                }
                if VoiceSettings.modeSwitchKey.usesCapsLock,
                    let fixed = CapsLockGuard.shared.englishText(event.characters, flags: event.modifierFlags)
                {
                    client.insertText(fixed, replacementRange: Self.notFound)
                    lastCommittedChar = fixed.last
                    return true
                }
                lastCommittedChar = event.characters?.last
                return false
            }
        }

        // Shift + letter starts an inline English run (`GitHub`, `SwiftUI`) that persists
        // across following lowercase letters until Space/Return/punctuation/navigation.
        if Self.isShiftedLetter(event) {
            commitComposition(client)
            inlineEnglish.begin()
            if VoiceSettings.autoSpaceCNEN, let ch = event.characters, AutoSpace.needsSpace(previous: lastCommittedChar, inserting: ch) {
                let textToInsert: String
                if VoiceSettings.modeSwitchKey.usesCapsLock,
                    let fixed = CapsLockGuard.shared.englishText(ch, flags: event.modifierFlags)
                {
                    textToInsert = " " + fixed
                } else {
                    textToInsert = " " + ch
                }
                client.insertText(textToInsert, replacementRange: Self.notFound)
                lastCommittedChar = textToInsert.last
                return true
            }
            if VoiceSettings.modeSwitchKey.usesCapsLock,
                let fixed = CapsLockGuard.shared.englishText(event.characters, flags: event.modifierFlags)
            {
                client.insertText(fixed, replacementRange: Self.notFound)
                lastCommittedChar = fixed.last
                return true
            }
            lastCommittedChar = event.characters?.last
            return false
        }

        // Space on an unconverted tail (e.g. "pinging" when not matched as English) commits raw letters + space.
        if event.keyCode == Self.spaceKeyCode, event.modifierFlags.isDisjoint(with: [.shift, .control, .option]),
            commitTypedWord(client: client)
        {
            return true
        }

        // Keep track of boundary-resetting keys for smart punctuation & AutoSpace.
        if event.keyCode == Self.backspaceKeyCode && !hasMarkedText {
            lastCommittedChar = nil
        }

        // Chinese-mode full-width punctuation mapping (when enabled and not paging with -/=).
        if VoiceSettings.chinesePunctuation == .chinese,
            let mapped = handleChinesePunctuation(event, client: client)
        {
            return mapped
        }

        guard
            let key = KeyTranslator.keyDown(
                keyCode: event.keyCode,
                characters: event.characters,
                charactersIgnoringModifiers: event.charactersIgnoringModifiers,
                flags: event.modifierFlags.subtracting(.capsLock))
        else { return false }

        let consumed = engine.process(session, key: key)
        syncUI(client: client)

        if !consumed {
            if [Self.returnKeyCode, Self.keypadEnterKeyCode, Self.tabKeyCode, Self.escapeKeyCode, 123, 124, 125, 126]
                .contains(event.keyCode)
            {
                lastCommittedChar = nil
            } else if let ch = event.characters, ch.count == 1 {
                lastCommittedChar = ch.first
            }
        }
        return consumed
    }

    // MARK: - Bilingual Typing Helpers

    private func commitTypedWord(client: IMKTextInput) -> Bool {
        guard let composition = engine.composition(session),
            UnconvertedTail.spaceCommitsLetters(
                preedit: composition.preedit, selection: composition.selection, caret: composition.caret),
            let raw = engine.flushRawInput(session)
        else { return false }
        Log.ime.info("space on unconverted tail: committed as typed")
        let spaced = VoiceSettings.autoSpaceCNEN ? AutoSpace.padded(raw, previous: lastCommittedChar) : raw
        let text = spaced + " "
        client.insertText(text, replacementRange: Self.notFound)
        lastCommittedChar = " "
        hasMarkedText = false
        syncUI(client: client)
        return true
    }

    private func handleChinesePunctuation(_ event: NSEvent, client: IMKTextInput) -> Bool? {
        guard event.modifierFlags.isDisjoint(with: [.command, .control, .option]),
            let chars = event.characters, chars.count == 1, let ch = chars.first
        else { return nil }

        let composition = engine.composition(session)
        let isComposing = composition != nil && composition?.isSuggestion == false
        // While composing, `-` and `=` page candidates via Rime key_binder.
        if isComposing && (ch == "-" || ch == "=") {
            return nil
        }

        guard let mapped = bilingualPunctuation.map(ch, previousCharacter: lastCommittedChar) else {
            return nil
        }

        if let composition {
            if composition.isSuggestion {
                engine.dismissSuggestions(session)
            } else if UnconvertedTail.spaceCommitsLetters(
                preedit: composition.preedit, selection: composition.selection, caret: composition.caret),
                let raw = engine.flushRawInput(session)
            {
                insertCommittedText(raw, client: client)
            } else {
                _ = engine.process(session, key: RimeKeyEvent(keycode: 0x0020, mask: 0))
                syncUI(client: client)
                engine.dismissSuggestions(session)
                CandidatePanel.shared.hide()
            }
        }

        client.insertText(mapped, replacementRange: Self.notFound)
        lastCommittedChar = mapped.last
        return true
    }

    private static func isShiftedLetter(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags
        guard flags.contains(.shift), flags.isDisjoint(with: [.control, .option]),
            let scalar = event.charactersIgnoringModifiers?.unicodeScalars.first
        else { return false }
        return (0x41...0x5A).contains(scalar.value) || (0x61...0x7A).contains(scalar.value)
    }

    private func syncShiftTapSide() {
        if let side = VoiceSettings.modeSwitchKey.shiftSide, shiftTap.side != side {
            shiftTap = ShiftTapDetector(side: side)
        }
    }

    // MARK: - Mode Switching

    private func modeKeyPressed(flags: NSEvent.ModifierFlags) {
        let shift = CapsLockGuard.shiftHeld(flags)
        let action = CapsLockGuard.shared.press(shift: shift, at: ProcessInfo.processInfo.systemUptime)
        Log.ime.info(
            "mode key: shift \(shift ? "held" : "up", privacy: .public), real lock \(flags.contains(.capsLock) ? "on" : "off", privacy: .public), \(action.map { String(describing: $0) } ?? "duplicate, ignored", privacy: .public)")
        guard let action, let client = self.client() else { return }
        switch action {
        case .switchLanguage: _ = switchMode(client: client)
        case .capsLockOn: capsLockTurnedOn(client: client)
        case .capsLockOff: CandidatePanel.shared.presentTip("Caps Lock off", anchor: caretRect(client), duration: 0.9)
        }
    }

    private func capsLockTurnedOn(client: IMKTextInput) {
        inlineEnglish.reset()
        if mode == .chinese {
            commitComposition(client)
            mode = .english
            InputStatus.mode = .english
            Self.modeMemory.record(mode: .english, for: client.bundleIdentifier())
            applyKeyboard(client: client)
        }
        CandidatePanel.shared.presentTip("Caps Lock on", anchor: caretRect(client), duration: 0.9)
    }

    @discardableResult
    private func switchMode(client: IMKTextInput) -> Bool {
        if mode == .english {
            guard !SecureInput.isActive else {
                Log.ime.info("switch refused: secure input")
                return false
            }
            guard engine.isReady, ensureSession() else {
                Log.ime.info("switch refused: Rime \(String(describing: self.engine.state), privacy: .public)")
                if engine.state == .deploying {
                    CandidatePanel.shared.presentTip("Deploying Rime…", anchor: caretRect(client))
                }
                return false
            }
        } else {
            inlineEnglish.reset()
            commitComposition(client)
        }
        mode.toggle()
        InputStatus.mode = mode
        Self.modeMemory.record(mode: mode, for: client.bundleIdentifier())
        Log.ime.info(
            "mode now \(String(describing: self.mode), privacy: .public) in \(self.tag, privacy: .public), marked text \(self.hasMarkedText)")
        applyKeyboard(client: client)
        CandidatePanel.shared.presentTip(mode.announcement, anchor: caretRect(client), duration: 0.85)
        return true
    }

    private func applyKeyboard(client: IMKTextInput?) {
        client?.overrideKeyboard(
            withKeyboardNamed: mode == .chinese ? KeyboardLayout.pinyinBase : KeyboardLayout.english)
    }

    // MARK: - Voice

    private func handleVoice(_ event: NSEvent, client: IMKTextInput) -> Bool? {
        if !pushToTalk.isDown, pushToTalk.key != VoiceSettings.pushToTalkKey {
            pushToTalk = PushToTalkDetector(key: VoiceSettings.pushToTalkKey)
        }
        let toggle = VoiceSettings.triggerMode == .toggle
        let shift = event.modifierFlags.contains(.shift)
        let isTriggerKey = !pushToTalk.key.isModifier && pushToTalk.key.matches(keyCode: event.keyCode)
        switch event.type {
        case .flagsChanged:
            if event.keyCode == pushToTalk.key.keyCode {
                Log.ime.info(
                    "push-to-talk key event: flags 0x\(String(event.modifierFlags.rawValue, radix: 16), privacy: .public), was \(self.pushToTalk.isDown ? "down" : "up", privacy: .public)")
            }
            switch pushToTalk.flagsChanged(keyCode: event.keyCode, flags: event.modifierFlags) {
            case .press:
                if toggle { modifierTap.press(at: event.timestamp) } else { beginVoice(client: client) }
            case .release:
                if !toggle {
                    endVoice(skipRefine: shift)
                } else if modifierTap.release(at: event.timestamp) {
                    toggleVoice(client: client, skipRefine: shift)
                }
            case nil: break
            }
            return voice == nil && pendingRefine == nil ? nil : false
        case .keyDown where isTriggerKey:
            Log.ime.info("dictation key down, was \(self.pushToTalk.isDown ? "down" : "up", privacy: .public)")
            if pushToTalk.keyDown(keyCode: event.keyCode) == .press {
                if toggle { toggleVoice(client: client, skipRefine: shift) } else { beginVoice(client: client) }
            }
            return true
        case .keyUp where isTriggerKey:
            if pushToTalk.keyUp(keyCode: event.keyCode) == .release, !voiceToggled { endVoice(skipRefine: shift) }
            return true
        case .keyDown:
            modifierTap.interrupt()
            if let pending = pendingRefine {
                Self.cancelPendingRefine(pending)
                finishRefine(id: pending.id, refined: nil)
                return nil
            }
            guard voice != nil else { return nil }
            if voiceReleased {
                return true
            }
            if voiceToggled {
                if event.keyCode == Self.escapeKeyCode {
                    cancelVoice(client: client)
                } else {
                    endVoice(skipRefine: false)
                }
                return true
            }
            cancelVoice(client: client)
            return nil
        default:
            return nil
        }
    }

    private func toggleVoice(client: IMKTextInput, skipRefine: Bool) {
        if voice == nil {
            beginVoice(client: client, toggled: true)
        } else if !voiceReleased {
            endVoice(skipRefine: skipRefine)
        }
    }

    private func beginVoice(client: IMKTextInput, toggled: Bool = false) {
        guard voice == nil, !hasMarkedText else { return }
        if engine.hasSession(session) {
            engine.dismissSuggestions(session)
            CandidatePanel.shared.hide()
        }
        guard !SecureInput.isActive else {
            CandidatePanel.shared.presentTip("Voice is off in password fields.", anchor: caretRect(client), duration: 2)
            return
        }
        let recognition = VoiceSettings.recognition(hint: mode == .chinese ? .chinese : .english)
        let context = captureContext(client)
        dictation = context
        let hints = VocabularyHints.terms(
            before: context.before, style: context.style, custom: AppPaths.customVocabulary())
        let session = VoiceSession(
            recognition: recognition, hints: hints,
            silenceTimeout: toggled ? VoiceSettings.toggleSilenceTimeout : nil)
        session.onText = { [weak self, weak session] text in
            guard let self, let session, self.voice === session else { return }
            self.showVoiceText(text)
        }
        session.onFinish = { [weak self, weak session] text in
            guard let self, let session, self.voice === session else { return }
            self.commitVoice(text)
        }
        session.onLevel = { level in VoiceHUD.shared.setLevel(level) }
        session.onFailure = { [weak self, weak session] error in
            guard let self, let session, self.voice === session else { return }
            self.failVoice(error, recognition: recognition)
        }
        session.onSilence = { [weak self, weak session] in
            guard let self, let session, self.voice === session else { return }
            self.endVoice(skipRefine: false)
        }
        voice = session
        voiceToggled = toggled
        voiceReleased = false
        skipRefine = false
        if VoiceSettings.refinementEngine == .localMLX, MLXRefiner.isAvailable {
            Task { await MLXRefiner.shared.warmUp() }
        }
        Log.ime.info(
            "voice start in \(client.bundleIdentifier() ?? "?", privacy: .public), \(hints.count) hint terms, \(toggled ? "toggle" : "hold", privacy: .public)")
        VoiceStatus.phase = .listening
        VoiceHUD.shared.show(.listening, anchor: caretRect(client))
        session.start()
    }

    private func captureContext(_ client: IMKTextInput) -> DictationContext {
        let style = AppStyle.forApp(client.bundleIdentifier())
        let selection = client.selectedRange()
        let caret = selection.location == NSNotFound ? nil : selection.location
        let context = recent.context(style: style, currentCaret: caret) ?? readField(client, selection: selection, style: style)
        Log.ime.info(
            "voice context: \(context.source.rawValue, privacy: .public), \(context.before?.count ?? 0) before, \(context.after?.count ?? 0) after, style \(style.rawValue, privacy: .public)")
        return context
    }

    private func readField(_ client: IMKTextInput, selection: NSRange, style: AppStyle) -> DictationContext {
        guard selection.location != NSNotFound else {
            return DictationContext(style: style, before: nil, after: nil, source: .none)
        }
        let start = max(0, selection.location - DictationContext.beforeLimit)
        let before = selection.location > start
            ? client.attributedSubstring(from: NSRange(location: start, length: selection.location - start))?.string
            : nil
        let end = NSMaxRange(selection)
        let total = client.length()
        let available = total == NSNotFound || total < end ? DictationContext.afterLimit : total - end
        let after = available > 0
            ? client.attributedSubstring(from: NSRange(location: end, length: min(available, DictationContext.afterLimit)))?.string
            : nil
        let source: DictationContext.Source = before == nil && after == nil ? .none : .field
        return DictationContext(style: style, before: before, after: after, source: source)
    }

    private func endVoice(skipRefine: Bool) {
        guard let voice, !voiceReleased else { return }
        Log.ime.info("voice key released")
        voiceReleased = true
        self.skipRefine = skipRefine
        voice.finish()
    }

    private func cancelVoice(client: IMKTextInput?) {
        if voice != nil { Log.ime.info("voice cancelled (another key, or focus moved)") }
        voice?.cancel()
        voice = nil
        dictation = nil
        voiceReleased = false
        voiceToggled = false
        if let client { clearMarkedText(client) }
        setVoiceIdle()
    }

    private func showVoiceText(_ text: String) {
        guard !text.isEmpty, let client = self.client() else {
            if !text.isEmpty { Log.ime.error("voice text with no client to show it in") }
            return
        }
        Log.ime.debug("voice marked text: \(text.count) characters")
        let marked = NSMutableAttributedString(string: text)
        marked.addAttribute(
            .underlineStyle, value: NSUnderlineStyle.single.rawValue,
            range: NSRange(location: 0, length: marked.length))
        client.setMarkedText(
            marked, selectionRange: NSRange(location: marked.length, length: 0), replacementRange: Self.notFound)
        hasMarkedText = true
    }

    private func commitVoice(_ text: String) {
        let context = dictation
        voice = nil
        dictation = nil
        voiceReleased = false
        voiceToggled = false
        guard let client = self.client() else {
            setVoiceIdle()
            Log.ime.error("voice finished with no client to write into")
            return
        }
        Log.ime.info("voice final: \(text.count) characters, into \(client.bundleIdentifier() ?? "?", privacy: .public)")
        if text.isEmpty {
            setVoiceIdle()
            clearMarkedText(client)
            return
        }
        guard !skipRefine else {
            setVoiceIdle()
            insertVoiceText(text, context: context, client: client)
            return
        }

        switch VoiceSettings.refinementEngine {
        case .localMLX:
            if MLXRefiner.isAvailable {
                beginLocalMLXRefine(raw: text, context: context, client: client)
            } else {
                Log.ime.info("local MLX unavailable; committing raw speech transcript")
                setVoiceIdle()
                insertVoiceText(text, context: context, client: client)
            }
        case .externalCLI:
            if VoiceSettings.agentBackend != .off, let target = AgentRefiner.activeBackend() {
                beginAgentRefine(raw: text, context: context, backend: target.backend, client: client)
            } else {
                setVoiceIdle()
                insertVoiceText(text, context: context, client: client)
            }
        case .off:
            setVoiceIdle()
            insertVoiceText(text, context: context, client: client)
        }
    }

    private func beginLocalMLXRefine(raw: String, context: DictationContext?, client: IMKTextInput) {
        let id = UUID()
        let mode = VoiceSettings.refineMode
        pendingRefine = PendingRefine(id: id, engine: .localMLX, raw: raw, context: context)
        VoiceStatus.phase = .refining("MLX")
        VoiceHUD.shared.show(.refining("MLX"), anchor: caretRect(client))
        Task {
            let result = await MLXRefiner.shared.refine(id: id, transcript: raw, mode: mode, context: context)
            await MainActor.run { self.finishRefine(id: id, refined: result.accepted) }
        }
    }

    private func beginAgentRefine(raw: String, context: DictationContext?, backend: AgentBackend, client: IMKTextInput) {
        let id = UUID()
        let mode = VoiceSettings.refineMode
        pendingRefine = PendingRefine(id: id, engine: .externalCLI, raw: raw, context: context)
        VoiceStatus.phase = .refining(backend.shortName)
        VoiceHUD.shared.show(.refining(backend.shortName), anchor: caretRect(client))
        Task {
            let result = await AgentRefiner.shared.refine(id: id, transcript: raw, mode: mode, context: context)
            await MainActor.run { self.finishRefine(id: id, refined: result.accepted) }
        }
    }

    private func finishRefine(id: UUID, refined: String?) {
        guard let pending = pendingRefine, pending.id == id else { return }
        pendingRefine = nil
        setVoiceIdle()
        guard let client = self.client() else { return }
        insertVoiceText(refined ?? pending.raw, context: pending.context, client: client)
    }

    private func insertVoiceText(_ text: String, context: DictationContext?, client: IMKTextInput) {
        let fitted = SentenceJoin.fitted(text, before: context?.before, after: context?.after)
        let padded = VoiceSpacing.padded(fitted, before: context?.before?.last, after: context?.after?.first)
        Log.ime.info("voice insert: \(text.count) characters, \(padded.count - text.count) spaces added")
        client.insertText(padded, replacementRange: Self.notFound)
        lastCommittedChar = padded.last
        hasMarkedText = false
        let caret = client.selectedRange().location
        recent.record(padded, context: context, caretAfter: caret == NSNotFound ? nil : caret)
    }

    private func failVoice(_ error: VoiceError, recognition: Recognition) {
        voice = nil
        dictation = nil
        voiceReleased = false
        voiceToggled = false
        setVoiceIdle()
        guard let client = self.client() else { return }
        clearMarkedText(client)
        let anchor = caretRect(client)
        if case .assetsMissing = error {
            installSpeechAssets(locales: recognition.locales, anchor: anchor)
        } else {
            Log.ime.error("voice failed: \(error.message, privacy: .public)")
            CandidatePanel.shared.presentTip(error.message, anchor: anchor, duration: 4)
        }
    }

    private func installSpeechAssets(locales: [Locale], anchor: NSRect) {
        CandidatePanel.shared.presentTip("Downloading speech data…", anchor: anchor, duration: 600)
        VoiceAssets.install(locales: locales) { [weak self] result in
            guard let self, self.voice == nil else { return }
            switch result {
            case .success:
                CandidatePanel.shared.presentTip("Speech data is ready. Press the key and speak.", anchor: anchor, duration: 3)
            case .failure(let error):
                Log.ime.error("speech data install failed: \(error.message, privacy: .public)")
                CandidatePanel.shared.presentTip(error.message, anchor: anchor, duration: 4)
            }
        }
    }

    private func setVoiceIdle() {
        VoiceHUD.shared.hide()
        VoiceStatus.phase = .idle
    }

    private func clearMarkedText(_ client: IMKTextInput) {
        guard hasMarkedText else { return }
        client.setMarkedText("", selectionRange: NSRange(location: 0, length: 0), replacementRange: Self.notFound)
        hasMarkedText = false
    }

    // MARK: - Session & UI sync

    private func ensureSession() -> Bool {
        guard engine.isReady else { return false }
        if engine.hasSession(session) { return true }
        session = engine.createSession()
        if session == 0 { Log.ime.error("could not create a Rime session") }
        return session != 0
    }

    private func insertCommittedText(_ text: String, client: IMKTextInput) {
        let output = VoiceSettings.autoSpaceCNEN ? AutoSpace.padded(text, previous: lastCommittedChar) : text
        client.insertText(output, replacementRange: Self.notFound)
        lastCommittedChar = output.last
        hasMarkedText = false
    }

    private func syncUI(client: IMKTextInput) {
        if let text = engine.takeCommit(session), !text.isEmpty {
            insertCommittedText(text, client: client)
        }

        guard let composition = engine.composition(session) else {
            if hasMarkedText {
                client.setMarkedText("", selectionRange: NSRange(location: 0, length: 0), replacementRange: Self.notFound)
                hasMarkedText = false
            }
            CandidatePanel.shared.hide()
            return
        }

        if composition.isSuggestion {
            clearMarkedText(client)
        } else {
            showMarkedText(composition, client: client)
        }
        showCandidates(composition, client: client)
    }

    private func showMarkedText(_ composition: RimeComposition, client: IMKTextInput) {
        let text = NSMutableAttributedString(string: composition.preedit)
        let whole = NSRange(location: 0, length: text.length)
        text.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: whole)
        let selection = composition.selection
        if selection.length > 0, NSMaxRange(selection) <= text.length {
            text.addAttribute(.underlineStyle, value: NSUnderlineStyle.thick.rawValue, range: selection)
        }
        client.setMarkedText(
            text,
            selectionRange: NSRange(location: min(composition.caret, text.length), length: 0),
            replacementRange: Self.notFound)
        hasMarkedText = true
    }

    private func showCandidates(_ composition: RimeComposition, client: IMKTextInput) {
        guard !composition.candidates.isEmpty else {
            CandidatePanel.shared.hide()
            return
        }
        let rows = composition.candidates.map {
            CandidateRow(label: $0.label, text: $0.text, comment: $0.comment)
        }
        CandidatePanel.shared.present(
            rows: rows,
            highlighted: composition.highlighted,
            pageInfo: composition.isSuggestion ? nil : (composition.pageNo, composition.isLastPage),
            anchor: caretRect(client)
        ) { [weak self] index in
            self?.pickCandidate(at: index)
        }
    }

    private func pickCandidate(at index: Int) {
        guard engine.hasSession(session), let client = self.client() else { return }
        if engine.selectCandidateOnCurrentPage(session, index: index) {
            syncUI(client: client)
        }
    }

    private func caretRect(_ client: IMKTextInput) -> NSRect {
        var rect = NSRect.zero
        _ = client.attributes(forCharacterIndex: 0, lineHeightRectangle: &rect)
        return rect
    }

    // MARK: - Native macOS Input Source Menu

    /// Injects Cadence controls directly into macOS's native Input Source menu (no separate tray icon required).
    override func menu() -> NSMenu! {
        let availableVersion = MainActor.assumeIsolated { UpdateStore.shared.availableRelease?.version }
        return Self.buildInputSourceMenu(
            mode: InputStatus.mode,
            microphoneStatus: MicrophonePermission.status,
            availableUpdateVersion: availableVersion,
            target: self)
    }

    /// Opens the native Settings window when invoked from System Settings > Keyboard > Input Sources.
    override func showPreferences(_ sender: Any!) {
        openSettingsFromMenu(sender)
    }

    /// Builds the flat IMK-compatible menu inserted into the system Input Source dropdown.
    static func buildInputSourceMenu(
        mode: InputMode,
        microphoneStatus: PermissionStatus,
        availableUpdateVersion: String? = nil,
        target: AnyObject?
    ) -> NSMenu {
        let menu = NSMenu(title: "Cadence")
        menu.autoenablesItems = false

        // Prominent top slot for Cadence Settings, visually distinct from macOS's bottom "Open Keyboard Settings…".
        let settingsItem = NSMenuItem(
            title: "Cadence Settings…",
            action: #selector(openSettingsFromMenu(_:)),
            keyEquivalent: "")
        settingsItem.target = target
        settingsItem.isEnabled = true
        settingsItem.attributedTitle = NSAttributedString(
            string: "Cadence Settings…",
            attributes: [.font: NSFont.boldSystemFont(ofSize: 14)])
        if let baseIcon = NSImage(
            systemSymbolName: "gearshape.fill",
            accessibilityDescription: "Cadence Settings")
        {
            let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .semibold)
            let icon = baseIcon.withSymbolConfiguration(config) ?? baseIcon
            icon.isTemplate = true
            settingsItem.image = icon
        }
        menu.addItem(settingsItem)
        menu.addItem(.separator())

        func add(_ title: String, _ action: Selector?, enabled: Bool = true) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = target
            item.isEnabled = enabled && action != nil
            menu.addItem(item)
        }

        let switchTitle = mode == .english ? "Switch to 中文 (Pinyin)" : "Switch to English"
        add(switchTitle, #selector(toggleModeFromMenu(_:)))

        switch microphoneStatus {
        case .allowed:
            break
        case .notDetermined:
            add("Allow Microphone Access…", #selector(requestMicrophoneFromMenu(_:)))
        case .denied:
            add("Microphone Access Denied…", #selector(openMicrophoneSettingsFromMenu(_:)))
        case .restricted:
            add("Microphone Restricted", nil, enabled: false)
        }

        let updateTitle = availableUpdateVersion.map { "Update to Cadence \($0)…" } ?? "Check for Updates…"
        add(updateTitle, #selector(checkForUpdatesFromMenu(_:)))

        return menu
    }

    @objc func toggleModeFromMenu(_ sender: Any?) {
        if let client = self.client() {
            _ = switchMode(client: client)
        } else {
            NotificationCenter.default.post(name: .toggleInputModeRequested, object: nil)
        }
    }

    @objc func requestMicrophoneFromMenu(_ sender: Any?) {
        MicrophonePermission.request { _ in }
    }

    @objc func openMicrophoneSettingsFromMenu(_ sender: Any?) {
        MicrophonePermission.openSettings()
    }

    @objc func openSettingsFromMenu(_ sender: Any?) {
        Task { @MainActor in
            SettingsWindowController.shared.show()
        }
    }

    @objc func checkForUpdatesFromMenu(_ sender: Any?) {
        Task { @MainActor in
            SettingsWindowController.shared.show(tab: .about)
            if UpdateStore.shared.availableRelease == nil && !UpdateStore.shared.isBusy {
                await UpdateStore.shared.checkNow(userInitiated: true)
            }
        }
    }
}
