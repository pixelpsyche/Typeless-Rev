import Foundation
import Testing
import CadenceCore

@Suite struct LocalMLXModelTests {
    @Test func testDefaultModelIsQwen3_0_6B() {
        #expect(LocalMLXModel.defaultModel == .qwen3_0_6b)
        #expect(LocalMLXModel.qwen3_0_6b.parameterBillions == 0.6)
        #expect(LocalMLXModel.qwen3_0_6b.repository == "mlx-community/Qwen3-0.6B-4bit")
    }

    @Test func testCatalogPassesPolicyValidation() throws {
        try LocalMLXModel.validateCatalog()
        for model in LocalMLXModel.allCases {
            #expect(model.isMLX4Bit)
            #expect(LocalMLXModel.isAllowed(model))
            if !model.isAllowlistedException {
                #expect(model.parameterBillions < LocalMLXModel.maxAllowedParametersBillions)
            }
            #expect(model.repository.hasPrefix("mlx-community/"))
            #expect(model.revision.count == 40)
            #expect(model.weightsFile.sha256?.count == 64)
            #expect(model.downloadBaseURL.absoluteString.hasPrefix("https://huggingface.co/\(model.repository)/resolve/\(model.revision)"))
            #expect(model.downloadURL.absoluteString.hasSuffix("/model.safetensors"))
            #expect(model.sourceURL.scheme == "https")
        }
    }

    @Test func testUnder2BPolicyRejects2BAndLargerArbitraryModels() {
        #expect(LocalMLXModel.maxAllowedParametersBillions == 2.0)

        // Strictly under 2.0B allowed.
        #expect(LocalMLXModel.isAllowed(parameterBillions: 0.6))
        #expect(LocalMLXModel.isAllowed(parameterBillions: 1.5))
        #expect(LocalMLXModel.isAllowed(parameterBillions: 1.7))
        #expect(LocalMLXModel.isAllowed(parameterBillions: 1.99))

        // Invalid, 2.0B boundary, and >= 2.0B rejected.
        #expect(!LocalMLXModel.isAllowed(parameterBillions: 0.0))
        #expect(!LocalMLXModel.isAllowed(parameterBillions: -1.0))
        #expect(!LocalMLXModel.isAllowed(parameterBillions: .infinity))
        #expect(!LocalMLXModel.isAllowed(parameterBillions: .nan))
        #expect(!LocalMLXModel.isAllowed(parameterBillions: 2.0))
        #expect(!LocalMLXModel.isAllowed(parameterBillions: 3.0))
        #expect(!LocalMLXModel.isAllowed(parameterBillions: 4.0))
        #expect(!LocalMLXModel.isAllowed(parameterBillions: 9.0))

        // Arbitrary non-allowlisted >= 2B repositories rejected even with repository check.
        #expect(!LocalMLXModel.isAllowed(parameterBillions: 2.0, repository: "mlx-community/Gemma-2B-4bit"))
        #expect(!LocalMLXModel.isAllowed(parameterBillions: 3.0, repository: "mlx-community/Qwen2.5-3B-Instruct-4bit"))
        #expect(!LocalMLXModel.isAllowed(parameterBillions: 4.0, repository: "mlx-community/Qwen3-4B-4bit"))
        #expect(!LocalMLXModel.isAllowed(parameterBillions: 9.0, repository: "mlx-community/Qwen3-9B-4bit"))
    }

    @Test func testNanbeige43_3BAllowlistedMetadataAndURLs() {
        let nanbeige = LocalMLXModel.nanbeige43_3b
        #expect(nanbeige.parameterBillions == 3.0)
        #expect(nanbeige.isAllowlistedException)
        #expect(LocalMLXModel.isAllowed(nanbeige))
        #expect(LocalMLXModel.isAllowed(parameterBillions: 3.0, repository: "mlx-community/Nanbeige4.3-3B-OptiQ-4bit"))
        #expect(nanbeige.repository == "mlx-community/Nanbeige4.3-3B-OptiQ-4bit")
        #expect(nanbeige.revision == "c87780909fd6a2b9074c35a7bbc2ff6dd74c8d13")
        #expect(nanbeige.sourceURL.absoluteString == "https://huggingface.co/Nanbeige/Nanbeige4.3-3B")
        #expect(
            nanbeige.downloadBaseURL.absoluteString
                == "https://huggingface.co/mlx-community/Nanbeige4.3-3B-OptiQ-4bit/resolve/c87780909fd6a2b9074c35a7bbc2ff6dd74c8d13")
        #expect(nanbeige.supportsThinkingToggle)
        #expect(nanbeige.weightsFile.sha256 == "ad32565c6c05204f33e47524b331087e4cbc20eac7f459a21113364c597df835")
        #expect(nanbeige.weightsFile.expectedBytes == 3_303_644_245)

        let configNames = Set(nanbeige.configFiles.map(\.name))
        #expect(configNames.contains("config.json"))
        #expect(configNames.contains("generation_config.json"))
        #expect(configNames.contains("tokenizer_config.json"))
        #expect(configNames.contains("chat_template.jinja"))
        #expect(configNames.contains("tokenizer.json"))
        let tokenizerFile = nanbeige.configFiles.first { $0.name == "tokenizer.json" }
        #expect(tokenizerFile?.sha256 == "1d858a0fc007f22af6ae18bfa1ae52d30e398aa9cd1ea06e7777176869346a3f")
    }

    @Test func testThinkingToggleFlagMatchesModelFamily() {
        #expect(LocalMLXModel.qwen3_0_6b.supportsThinkingToggle)
        #expect(LocalMLXModel.qwen3_1_7b.supportsThinkingToggle)
        #expect(LocalMLXModel.nanbeige43_3b.supportsThinkingToggle)
        #expect(!LocalMLXModel.qwen25_1_5b.supportsThinkingToggle)
    }

    @Test func testRefinementEngineCases() {
        #expect(RefinementEngine.allCases == [.localMLX, .externalCLI, .off])
        #expect(RefinementEngine.localMLX.shortName == "MLX")
        #expect(RefinementEngine.externalCLI.shortName == "CLI")
        #expect(RefinementEngine.off.shortName == "Off")
    }
}
