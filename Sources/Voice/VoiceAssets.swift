import Speech

/// Downloads the on-device speech model for a locale. Apple stores it system-wide,
/// so this is a one-time cost per locale.
enum VoiceAssets {
    /// Main thread only.
    private(set) static var isInstalling = false

    /// Models found installed in this process. Models are only ever added by us or the system, so a
    /// yes stays true and the next key press skips the inventory lookup.
    private static let lock = NSLock()
    nonisolated(unsafe) private static var knownInstalled: Set<String> = []

    private static func cacheKey(_ model: SpeechModel, _ locale: Locale) -> String {
        "\(model):\(locale.identifier)"
    }

    /// Installs the models for `locales` (those already installed cost nothing).
    /// `completion` runs on the main thread.
    static func install(
        locales: [Locale], model: SpeechModel, completion: @escaping (Result<Void, VoiceError>) -> Void
    ) {
        guard !isInstalling else { return }
        isInstalling = true
        Task {
            let result: Result<Void, VoiceError>
            do {
                for locale in locales { try await download(locale: locale, model: model) }
                result = .success(())
            } catch let error as VoiceError {
                result = .failure(error)
            } catch {
                result = .failure(.engine(error.localizedDescription))
            }
            await MainActor.run {
                isInstalling = false
                completion(result)
            }
        }
    }

    static func install(locale: Locale, model: SpeechModel, completion: @escaping (Result<Void, VoiceError>) -> Void) {
        install(locales: [locale], model: model, completion: completion)
    }

    /// Whether the on-device models for all of `locales` are already on this Mac.
    static func areInstalled(locales: [Locale], model: SpeechModel) async -> Bool {
        for locale in locales {
            guard let resolved = await model.supportedLocale(equivalentTo: locale) else { return false }
            guard await isInstalled(model, locale: resolved) else { return false }
        }
        return true
    }

    /// `AssetInventory.status` alone is not enough: in a fresh process it answers `.supported` for
    /// models that are on disk and transcribe fine, until something asks for an installation request.
    /// `installedLocales` is right from the start.
    static func isInstalled(_ model: SpeechModel, locale: Locale) async -> Bool {
        let key = cacheKey(model, locale)
        if lock.withLock({ knownInstalled.contains(key) }) { return true }
        var installed = await AssetInventory.status(forModules: [model.module(locale: locale)]) == .installed
        if !installed {
            installed = await model.installedLocales.contains { $0.identifier == locale.identifier }
        }
        if installed { lock.withLock { _ = knownInstalled.insert(key) } }
        return installed
    }

    static func download(locale: Locale, model: SpeechModel) async throws {
        guard let resolved = await model.supportedLocale(equivalentTo: locale) else {
            throw VoiceError.unsupportedLocale(locale.identifier)
        }
        _ = try await AssetInventory.reserve(locale: resolved)
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [model.module(locale: resolved)]) {
            try await request.downloadAndInstall()
        }
    }
}
