import CadenceCore
import Foundation

enum AppPaths {
    static let bundleID = "com.nyaaorick.inputmethod.Cadence"

    /// Schemas, dictionaries, and prebuilt binaries shipped inside the bundle.
    static var sharedDataDir: URL {
        Bundle.main.sharedSupportURL!.appendingPathComponent("rime")
    }

    /// Files copied into the user data directory on first run.
    static var seedDir: URL {
        Bundle.main.sharedSupportURL!.appendingPathComponent("user-seed")
    }

    static var appSupportDir: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Cadence")
    }

    /// Rime's user data: custom patches, learned phrases, compiled `build/`.
    /// `CADENCE_USER_DIR` redirects it for self-tests and isolated runs.
    static var userDataDir: URL {
        if let override = ProcessInfo.processInfo.environment["CADENCE_USER_DIR"] {
            return URL(fileURLWithPath: override)
        }
        return appSupportDir.appendingPathComponent("Rime")
    }

    /// Local MLX 4-bit refinement models, downloaded from the menu or `--install-mlx-model`.
    /// `CADENCE_MLX_DIR` redirects the base directory for self-tests and isolated runs.
    static var mlxModelsDir: URL {
        if let override = ProcessInfo.processInfo.environment["CADENCE_MLX_DIR"] {
            return URL(fileURLWithPath: override)
        }
        return appSupportDir.appendingPathComponent("Models/mlx")
    }

    static func mlxModelDir(for model: LocalMLXModel) -> URL {
        mlxModelsDir.appendingPathComponent(model.folderName)
    }

    /// Marker file written while MLX is loading or generating so repeated native crashes disable MLX.
    static var mlxCrashMarker: URL {
        appSupportDir.appendingPathComponent("mlx-active")
    }

    /// User-editable list of custom vocabulary hints for speech recognition (one term per line).
    static var vocabularyFile: URL {
        appSupportDir.appendingPathComponent("vocabulary.txt")
    }

    static var logDir: URL {
        userDataDir.appendingPathComponent("log")
    }

    /// Creates a commented starter `vocabulary.txt` if one does not exist yet.
    @discardableResult
    static func ensureVocabularyFile() -> URL {
        let url = vocabularyFile
        let fm = FileManager.default
        if !fm.fileExists(atPath: url.path) {
            try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let starter = """
                # Cadence custom speech recognition vocabulary (one term per line).
                # Lines starting with # are ignored. Changes take effect on the next dictation.
                # Examples:
                # Kubernetes
                # GraphQL
                # 张三
                """
            try? starter.write(to: url, atomically: true, encoding: .utf8)
        }
        return url
    }

    static func customVocabulary() -> [String] {
        guard let raw = try? String(contentsOf: vocabularyFile, encoding: .utf8) else { return [] }
        return VocabularyHints.parseCustom(raw)
    }
}

extension RimeEngine.Configuration {
    static var app: RimeEngine.Configuration {
        let level = ProcessInfo.processInfo.environment["CADENCE_LOG_LEVEL"].flatMap { Int32($0) } ?? 1
        return RimeEngine.Configuration(
            sharedDataDir: AppPaths.sharedDataDir,
            seedDir: AppPaths.seedDir,
            userDataDir: AppPaths.userDataDir,
            logDir: AppPaths.logDir,
            minLogLevel: level)
    }
}
