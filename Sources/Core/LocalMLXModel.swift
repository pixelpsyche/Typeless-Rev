import Foundation

/// Top-level refinement engine routing after Apple speech produces a raw transcript.
public enum RefinementEngine: String, CaseIterable, Sendable {
    case localMLX
    case externalCLI
    case off

    public var title: String {
        switch self {
        case .localMLX: return "Local MLX (On-Device)"
        case .externalCLI: return "External CLI Agent"
        case .off: return "Off (Raw Speech Only)"
        }
    }

    public var shortName: String {
        switch self {
        case .localMLX: return "MLX"
        case .externalCLI: return "CLI"
        case .off: return "Off"
        }
    }
}

/// One pinned file inside a Hugging Face MLX model repository.
public struct LocalMLXModelFile: Equatable, Sendable {
    public let name: String
    public let sha256: String?
    public let expectedBytes: Int64?

    public init(name: String, sha256: String? = nil, expectedBytes: Int64? = nil) {
        self.name = name
        self.sha256 = sha256
        self.expectedBytes = expectedBytes
    }
}

/// Policy violations caught by `LocalMLXModel.validateCatalog()`.
public enum LocalMLXPolicyError: Error, Equatable, Sendable {
    case disallowedModel(id: String, parameterBillions: Double, repository: String)
    case non4BitQuantization(id: String)
    case missingWeightsChecksum(id: String)
    case invalidDownloadURL(id: String)
}

/// Curated on-device MLX 4-bit models for in-process speech refinement.
///
/// Policy: strictly `< 2.0B` 4-bit MLX (`openbmb/MiniCPM5-1B-MLX`) plus the explicitly
/// allowlisted looped 3B exception (`mlx-community/Nanbeige4.3-3B-OptiQ-4bit`).
/// Arbitrary `>= 2.0B` checkpoints (4B, 9B, etc.) are rejected to protect IME memory headroom.
public enum LocalMLXModel: String, CaseIterable, Identifiable, Sendable {
    case minicpm5_1b = "minicpm5-1b"
    case nanbeige43_3b = "nanbeige4.3-3b"

    /// Default lightweight model (~610 MB on disk).
    public static let defaultModel: LocalMLXModel = .minicpm5_1b

    /// Strict upper parameter limit (exclusive) for general local MLX models, in billions.
    public static let maxAllowedParametersBillions: Double = 2.0

    /// Explicitly allowlisted MLX repositories exempt from the `< 2.0B` parameter ceiling.
    public static let allowlistedRepositories: Set<String> = [
        "mlx-community/Nanbeige4.3-3B-OptiQ-4bit",
    ]

    /// True only for positive parameter counts strictly below `maxAllowedParametersBillions` (`< 2.0B`).
    public static func isAllowed(parameterBillions: Double) -> Bool {
        parameterBillions.isFinite && parameterBillions > 0 && parameterBillions < maxAllowedParametersBillions
    }

    /// True when the parameter count is strictly `< 2.0B` or the repository is explicitly allowlisted.
    public static func isAllowed(parameterBillions: Double, repository: String) -> Bool {
        guard parameterBillions.isFinite, parameterBillions > 0 else { return false }
        return isAllowed(parameterBillions: parameterBillions) || allowlistedRepositories.contains(repository)
    }

    /// Validates a catalog entry against the parameter ceiling / allowlist and 4-bit MLX requirement.
    public static func isAllowed(_ model: LocalMLXModel) -> Bool {
        model.isMLX4Bit && isAllowed(parameterBillions: model.parameterBillions, repository: model.repository)
    }

    /// Validates every entry in `LocalMLXModel.allCases`.
    public static func validateCatalog() throws {
        for model in allCases {
            guard model.isMLX4Bit else {
                throw LocalMLXPolicyError.non4BitQuantization(id: model.rawValue)
            }
            guard isAllowed(parameterBillions: model.parameterBillions, repository: model.repository) else {
                throw LocalMLXPolicyError.disallowedModel(
                    id: model.rawValue,
                    parameterBillions: model.parameterBillions,
                    repository: model.repository)
            }
            guard let sha = model.weightsFile.sha256, sha.count == 64 else {
                throw LocalMLXPolicyError.missingWeightsChecksum(id: model.rawValue)
            }
            guard model.downloadBaseURL.scheme == "https",
                model.downloadURL.scheme == "https",
                model.sourceURL.scheme == "https"
            else {
                throw LocalMLXPolicyError.invalidDownloadURL(id: model.rawValue)
            }
        }
    }

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .minicpm5_1b: return "MiniCPM5 1B (4-bit)"
        case .nanbeige43_3b: return "Nanbeige4.3 3B OptiQ (4-bit)"
        }
    }

    public var title: String {
        switch self {
        case .minicpm5_1b: return "MiniCPM5 1B · 610 MB (Default)"
        case .nanbeige43_3b: return "Nanbeige4.3 3B · 3.3 GB (Looped)"
        }
    }

    public var shortName: String {
        switch self {
        case .minicpm5_1b: return "MiniCPM5 1B"
        case .nanbeige43_3b: return "Nanbeige 3B"
        }
    }

    public var parameterBillions: Double {
        switch self {
        case .minicpm5_1b: return 1.0
        case .nanbeige43_3b: return 3.0
        }
    }

    /// True for all curated MLX 4-bit (including OptiQ mixed 4-bit) checkpoints.
    public var isMLX4Bit: Bool { true }

    /// True when the model is permitted via explicit repository allowlist rather than `< 2.0B`.
    public var isAllowlistedException: Bool {
        Self.allowlistedRepositories.contains(repository)
    }

    /// True when the chat template accepts `enable_thinking: false` to skip reasoning tokens.
    public var supportsThinkingToggle: Bool { true }

    /// Pinned Hugging Face MLX repository (`owner/name`).
    public var repository: String {
        switch self {
        case .minicpm5_1b: return "openbmb/MiniCPM5-1B-MLX"
        case .nanbeige43_3b: return "mlx-community/Nanbeige4.3-3B-OptiQ-4bit"
        }
    }

    /// Pinned commit SHA so downloaded weights and checksums never drift.
    public var revision: String {
        switch self {
        case .minicpm5_1b: return "c973e24a2c77861038301f4e27d1b34a5931fc91"
        case .nanbeige43_3b: return "c87780909fd6a2b9074c35a7bbc2ff6dd74c8d13"
        }
    }

    /// Canonical upstream model card URL for display in Settings.
    public var sourceURL: URL {
        switch self {
        case .minicpm5_1b:
            return URL(string: "https://huggingface.co/openbmb/MiniCPM5-1B")!
        case .nanbeige43_3b:
            return URL(string: "https://huggingface.co/Nanbeige/Nanbeige4.3-3B")!
        }
    }

    /// Hugging Face page for the MLX-converted repository.
    public var repositoryURL: URL {
        URL(string: "https://huggingface.co/\(repository)")!
    }

    /// Base resolve URL for downloading pinned files directly from Hugging Face.
    public var downloadBaseURL: URL {
        URL(string: "https://huggingface.co/\(repository)/resolve/\(revision)")!
    }

    /// Direct download URL for the primary safetensors weights file.
    public var downloadURL: URL {
        downloadURL(for: weightsFile.name)
    }

    /// Direct download URL for a specific file in this pinned revision.
    public func downloadURL(for fileName: String) -> URL {
        downloadBaseURL.appendingPathComponent(fileName)
    }

    /// Metadata, config, and tokenizer files fetched before the weights.
    public var configFiles: [LocalMLXModelFile] {
        switch self {
        case .minicpm5_1b:
            return [
                LocalMLXModelFile(name: "config.json", expectedBytes: 926),
                LocalMLXModelFile(name: "generation_config.json", expectedBytes: 201),
                LocalMLXModelFile(name: "tokenizer_config.json", expectedBytes: 417),
                LocalMLXModelFile(name: "chat_template.jinja", expectedBytes: 9_062),
                LocalMLXModelFile(name: "model.safetensors.index.json", expectedBytes: 39_380),
                LocalMLXModelFile(
                    name: "tokenizer.json",
                    sha256: "3e065a558a034185fe299917b398685c1facd0169a9eea1e629eb30c171fed81",
                    expectedBytes: 9_894_271),
            ]
        case .nanbeige43_3b:
            return [
                LocalMLXModelFile(name: "config.json", expectedBytes: 44_019),
                LocalMLXModelFile(name: "generation_config.json"),
                LocalMLXModelFile(name: "tokenizer_config.json"),
                LocalMLXModelFile(name: "chat_template.jinja"),
                LocalMLXModelFile(name: "model.safetensors.index.json"),
                LocalMLXModelFile(
                    name: "tokenizer.json",
                    sha256: "1d858a0fc007f22af6ae18bfa1ae52d30e398aa9cd1ea06e7777176869346a3f",
                    expectedBytes: 18_450_979),
            ]
        }
    }

    /// Primary quantized weights file with pinned SHA-256 verification.
    public var weightsFile: LocalMLXModelFile {
        switch self {
        case .minicpm5_1b:
            return LocalMLXModelFile(
                name: "model.safetensors",
                sha256: "a23e0c5c79944a0b2cc92cb9ab79376b4dce41e2312383727e21ee43fe19cb4f",
                expectedBytes: 608_026_621)
        case .nanbeige43_3b:
            return LocalMLXModelFile(
                name: "model.safetensors",
                sha256: "ad32565c6c05204f33e47524b331087e4cbc20eac7f459a21113364c597df835",
                expectedBytes: 3_303_644_245)
        }
    }

    /// Files that must exist in the model directory for `isInstalled` to report true.
    public var requiredInstalledFiles: [String] {
        ["config.json", "tokenizer_config.json", "tokenizer.json", weightsFile.name]
    }

    /// Free disk headroom required before downloading.
    public var requiredFreeBytes: Int64 {
        switch self {
        case .minicpm5_1b: return 1_200_000_000
        case .nanbeige43_3b: return 4_500_000_000
        }
    }

    /// Approximate unified memory footprint once loaded, used for `MemoryGovernor.canLoad`.
    public var estimatedMemoryBytes: Int64 {
        switch self {
        case .minicpm5_1b: return 950_000_000
        case .nanbeige43_3b: return 3_800_000_000
        }
    }

    public var downloadSizeLabel: String {
        switch self {
        case .minicpm5_1b: return "610 MB"
        case .nanbeige43_3b: return "3.3 GB"
        }
    }

    public var downloadTitle: String {
        "Download (\(downloadSizeLabel))"
    }

    /// Scales local inference timeout for larger models.
    public var timeoutScale: Double {
        switch self {
        case .minicpm5_1b: return 1.15
        case .nanbeige43_3b: return 1.8
        }
    }

    /// Subfolder name under `Models/mlx/`.
    public var folderName: String { rawValue }
}
