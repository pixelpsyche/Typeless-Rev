import CadenceCore
import Darwin
import Foundation
import MLX
import MLXLLM
import MLXLMCommon

extension Notification.Name {
    static let mlxModelChanged = Notification.Name("CadenceMLXModelChanged")
}

/// Refines speech transcripts on-device in-process via MLX on Apple Silicon GPU.
///
/// Enforces `LocalMLXModel` policy (`< 2B` 4-bit MLX models + explicitly allowlisted
/// `Nanbeige4.3-3B-OptiQ-4bit`), suppresses reasoning tokens (`enable_thinking: false`),
/// respects `MemoryGovernor`, guards against repeated native crashes (`MLXCrashGuard`),
/// and automatically unloads weights + clears MLX GPU cache after `VoiceSettings.mlxIdleUnloadMinutes`.
actor MLXRefiner {
    static let shared = MLXRefiner()

    enum Residency: Equatable {
        case offloaded, loading, loaded
    }

    enum LoadError: Error {
        case disallowedModel(LocalMLXModel)
        case notInstalled(LocalMLXModel)
        case lowMemory
        case memoryPressure
    }

    /// Optional per-run override used by `--selftest-mlx` / `--refine-mlx` without mutating user defaults.
    nonisolated(unsafe) static var overrideModel: LocalMLXModel?

    nonisolated static var currentModel: LocalMLXModel {
        overrideModel ?? VoiceSettings.mlxModel
    }

    /// Current GPU residency state, observed by the menu bar UI. Main thread only.
    nonisolated(unsafe) private(set) static var residency = Residency.offloaded {
        didSet {
            if residency != oldValue {
                NotificationCenter.default.post(name: .mlxModelChanged, object: nil)
            }
        }
    }

    /// Model currently resident (or loading) in GPU memory. Main thread only.
    nonisolated(unsafe) private(set) static var loadedModel: LocalMLXModel?

    /// Cap MLX's reusable GPU buffer cache so short refinement runs keep memory headroom tight.
    private static let cacheLimit = 128 << 20  // 128 MB

    private var loading: Task<ModelContainer, Error>?
    private var loadingModel: LocalMLXModel?
    /// Bumped on `unload()` so a cancelled load cannot publish `.loaded` afterwards.
    private var generation = 0
    private var idleUnloadTask: Task<Void, Never>?

    private static let activeTasksLock = NSLock()
    nonisolated(unsafe) private static var activeTasks: [UUID: Task<String?, Never>] = [:]
    nonisolated(unsafe) private static var cancelledIDs: Set<UUID> = []

    // MARK: - Availability

    nonisolated static var isInstalled: Bool {
        isInstalled(currentModel)
    }

    nonisolated static func isInstalled(_ model: LocalMLXModel) -> Bool {
        let dir = AppPaths.mlxModelDir(for: model)
        let fm = FileManager.default
        return model.requiredInstalledFiles.allSatisfy {
            fm.fileExists(atPath: dir.appendingPathComponent($0).path)
        }
    }

    /// True when the selected local MLX model can run now or load on demand.
    nonisolated static var isAvailable: Bool {
        let model = currentModel
        guard LocalMLXModel.isAllowed(model) else { return false }
        guard isInstalled(model) else { return false }
        guard !VoiceSettings.mlxOffloaded else { return false }
        guard !VoiceSettings.mlxDisabledByCrash else { return false }
        guard MemoryGovernor.tier == 0 else { return false }
        return true
    }

    // MARK: - Lifecycle

    /// Preloads weights in the background (e.g. when push-to-talk begins) so refinement is warm.
    func warmUp() {
        guard Self.isAvailable else { return }
        _ = ensureContainer(for: Self.currentModel)
    }

    /// Explicit Load action from the menu.
    func load() {
        VoiceSettings.setMLXOffloaded(false)
        VoiceSettings.setMLXDisabledByCrash(false)
        VoiceSettings.setMLXCrashes(0)
        warmUp()
    }

    /// Explicit Offload action from the menu: frees memory and prevents auto-reload until Load.
    func offload() {
        VoiceSettings.setMLXOffloaded(true)
        unload()
    }

    /// Switches selected local MLX model, unloading any previously loaded weights first.
    func switchModel(to model: LocalMLXModel) {
        guard LocalMLXModel.isAllowed(model) else {
            Log.mlx.error("refused disallowed local MLX model: \(model.rawValue, privacy: .public)")
            return
        }
        guard model != Self.currentModel else { return }
        unload()
        VoiceSettings.setMLXModel(model)
        VoiceSettings.setMLXOffloaded(false)
        Log.mlx.info("local MLX model switched to \(model.rawValue, privacy: .public)")
    }

    /// Reschedules or cancels the idle auto-unload timer after the preference changes.
    func idleUnloadSettingChanged() {
        if loading != nil {
            scheduleIdleUnload()
        } else {
            idleUnloadTask?.cancel()
            idleUnloadTask = nil
        }
    }

    /// Releases model weights and flushes MLX's Metal buffer cache back to macOS.
    func unload() {
        generation += 1
        idleUnloadTask?.cancel()
        idleUnloadTask = nil
        loading?.cancel()
        loading = nil
        loadingModel = nil
        releaseCache()
        publish(.offloaded, model: nil)
        Log.mlx.info("local MLX model unloaded")
    }

    /// Immediately cancels an in-flight refinement request.
    nonisolated func cancel(id: UUID) {
        let task: Task<String?, Never>? = Self.activeTasksLock.withLock {
            Self.cancelledIDs.insert(id)
            return Self.activeTasks.removeValue(forKey: id)
        }
        task?.cancel()
        if task != nil {
            Log.mlx.info("local MLX refine cancelled: \(id.uuidString, privacy: .public)")
        }
    }

    // MARK: - Refinement

    /// Refines `transcript` in-process using the active local MLX model. Never throws.
    func refine(
        id: UUID = UUID(),
        transcript: String,
        mode: RefineMode = .polish,
        context: DictationContext? = nil,
        timeout: Duration? = nil,
        modelOverride: LocalMLXModel? = nil
    ) async -> (model: LocalMLXModel?, reply: String?, accepted: String?, elapsed: TimeInterval) {
        let started = Date()
        let trimmed = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return (nil, nil, nil, 0) }

        let model = modelOverride ?? Self.currentModel
        guard LocalMLXModel.isAllowed(model) else {
            Log.mlx.error("blocked disallowed local MLX model: \(model.rawValue, privacy: .public)")
            return (nil, nil, nil, 0)
        }
        guard Self.isInstalled(model) else {
            return (model, nil, nil, 0)
        }
        guard modelOverride != nil || (!VoiceSettings.mlxOffloaded && !VoiceSettings.mlxDisabledByCrash && MemoryGovernor.tier == 0) else {
            return (model, nil, nil, 0)
        }

        let alreadyCancelled: Bool = Self.activeTasksLock.withLock { Self.cancelledIDs.contains(id) }
        guard !alreadyCancelled else {
            Self.activeTasksLock.withLock { _ = Self.cancelledIDs.remove(id) }
            return (model, nil, nil, 0)
        }

        idleUnloadTask?.cancel()
        idleUnloadTask = nil

        let budget = timeout ?? RefinePrompt.localTimeout(for: transcript, scale: model.timeoutScale)
        let reply: String? = await firstResult(timeout: budget) { [self] in
            let work = Task<String?, Never> {
                try? await self.generate(transcript, model: model, mode: mode, context: context)
            }
            let registered: Bool = Self.activeTasksLock.withLock {
                if Self.cancelledIDs.contains(id) { return false }
                Self.activeTasks[id] = work
                return true
            }
            if !registered {
                work.cancel()
                return nil
            }
            return await work.value
        }

        Self.activeTasksLock.withLock {
            _ = Self.activeTasks.removeValue(forKey: id)
            _ = Self.cancelledIDs.remove(id)
        }

        let elapsed = Date().timeIntervalSince(started)
        if loading != nil {
            scheduleIdleUnload()
        }

        guard let reply else {
            Log.mlx.info(
                "local MLX \(model.rawValue, privacy: .public): no reply within timeout (\(String(format: "%.2f", elapsed), privacy: .public)s, \(transcript.count) chars in)")
            return (model, nil, nil, elapsed)
        }

        let accepted = RefinePrompt.acceptLocalJSON(reply, for: transcript, mode: mode, context: context)
        Log.mlx.info(
            "local MLX \(model.rawValue, privacy: .public): \(accepted == nil ? "rejected" : "accepted", privacy: .public) in \(String(format: "%.2f", elapsed), privacy: .public)s, \(transcript.count) chars in, \(accepted?.count ?? reply.count) out")
        return (model, reply, accepted, elapsed)
    }

    // MARK: - Internal loading & inference

    private func ensureContainer(for model: LocalMLXModel) -> Task<ModelContainer, Error> {
        if let loading, loadingModel == model { return loading }
        if loading != nil { unload() }

        guard LocalMLXModel.isAllowed(model) else {
            return Task { throw LoadError.disallowedModel(model) }
        }
        guard Self.isInstalled(model) else {
            return Task { throw LoadError.notInstalled(model) }
        }
        guard MemoryGovernor.tier == 0 else {
            Log.mlx.info("local MLX \(model.rawValue, privacy: .public) not loaded: memory pressure tier \(MemoryGovernor.tier)")
            return Task { throw LoadError.memoryPressure }
        }
        guard MemoryGovernor.canLoad(bytes: model.estimatedMemoryBytes) else {
            Log.mlx.info("local MLX \(model.rawValue, privacy: .public) not loaded: insufficient free memory")
            return Task { throw LoadError.lowMemory }
        }

        let directory = AppPaths.mlxModelDir(for: model)
        let loadGeneration = generation
        MLX.Memory.cacheLimit = Self.cacheLimit
        loadingModel = model
        publish(.loading, model: model)

        let task = Task<ModelContainer, Error> {
            let started = Date()
            MLXCrashGuard.shared.begin()
            defer { MLXCrashGuard.shared.end() }
            do {
                let container = try await LLMModelFactory.shared.loadContainer(
                    from: directory,
                    using: TransformersTokenizerLoader())
                Log.mlx.info(
                    "local MLX \(model.rawValue, privacy: .public) loaded in \(Date().timeIntervalSince(started), format: .fixed(precision: 2))s")
                self.finishLoad(generation: loadGeneration, model: model, succeeded: true)
                return container
            } catch {
                Log.mlx.error(
                    "local MLX \(model.rawValue, privacy: .public) failed to load: \(error.localizedDescription, privacy: .public)")
                self.finishLoad(generation: loadGeneration, model: model, succeeded: false)
                throw error
            }
        }
        loading = task
        return task
    }

    private func finishLoad(generation: Int, model: LocalMLXModel, succeeded: Bool) {
        guard generation == self.generation else { return }
        if !succeeded {
            loading = nil
            loadingModel = nil
            publish(.offloaded, model: nil)
        } else {
            publish(.loaded, model: model)
            scheduleIdleUnload()
        }
    }

    private func generate(
        _ transcript: String,
        model: LocalMLXModel,
        mode: RefineMode,
        context: DictationContext?
    ) async throws -> String {
        let container = try await ensureContainer(for: model).value
        try Task.checkCancellation()

        MLXCrashGuard.shared.begin()
        var finished = false
        defer { MLXCrashGuard.shared.end(succeeded: finished) }

        let instructions = RefinePrompt.localInstructions(
            for: transcript, mode: mode, style: context?.style ?? .plain, context: context)
        let maxTokens = RefinePrompt.maxTokens(for: transcript, mode: mode)
        let extraContext: [String: any Sendable]? =
            model.supportsThinkingToggle ? ["enable_thinking": false] : nil

        let session = ChatSession(
            container,
            instructions: instructions,
            generateParameters: GenerateParameters(maxTokens: maxTokens, temperature: 0),
            additionalContext: extraContext)
        var reply = ""
        var stoppedEarly = false
        for try await chunk in session.streamResponse(
            to: RefinePrompt.localUserMessage(for: transcript),
            role: .user
        ) {
            reply += chunk
            if RefinePrompt.extractJSONText(from: reply) != nil {
                stoppedEarly = true
                break
            }
        }
        if stoppedEarly {
            await session.synchronize()
        }
        try Task.checkCancellation()
        finished = true
        return reply
    }

    private func scheduleIdleUnload() {
        idleUnloadTask?.cancel()
        idleUnloadTask = nil
        let minutes = VoiceSettings.mlxIdleUnloadMinutes
        guard minutes > 0 else { return }
        let expectedGeneration = generation
        idleUnloadTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(minutes * 60))
            guard !Task.isCancelled, let self else { return }
            await self.unloadIfIdle(expectedGeneration: expectedGeneration)
        }
    }

    private func unloadIfIdle(expectedGeneration: Int) {
        guard generation == expectedGeneration, loading != nil else { return }
        Log.mlx.info("local MLX idle timeout reached; unloading model to reclaim memory")
        unload()
    }

    /// Clears MLX's Metal buffer cache immediately and re-clears briefly in case an in-flight
    /// cancelled generation releases its weight references slightly after `unload()`.
    private func releaseCache() {
        MLX.Memory.clearCache()
        malloc_zone_pressure_relief(nil, 0)
        Task { [weak self] in
            for _ in 0..<12 {
                try? await Task.sleep(for: .milliseconds(400))
                guard let self, await self.isUnloaded else { return }
                MLX.Memory.clearCache()
                malloc_zone_pressure_relief(nil, 0)
            }
        }
    }

    private var isUnloaded: Bool { loading == nil }

    private nonisolated func publish(_ residency: Residency, model: LocalMLXModel?) {
        DispatchQueue.main.async {
            Self.loadedModel = model
            Self.residency = residency
        }
    }
}
