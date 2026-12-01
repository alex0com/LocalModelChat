import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import GueeeCore

/// The seams for on-device models: the app registers the provider; everything HTTP-specific
/// leaves on-device connections alone.
@Suite("On-device connection", .serialized)
struct OnDeviceTests {
    struct StubProvider: InferenceProvider {
        func makeURLRequest(_ request: ChatRequest) throws -> URLRequest { throw InferenceError.invalidRequest("no HTTP") }

        func stream(_ request: ChatRequest) -> AsyncThrowingStream<StreamEvent, Error> {
            AsyncThrowingStream { continuation in
                continuation.yield(.contentDelta("hi"))
                continuation.yield(.finished(.stop))
                continuation.finish()
            }
        }

        func listModels() async throws -> [RemoteModel] { [RemoteModel(id: "mlx-community/Qwen3.5-2B-4bit", inputModalities: ["text", "image"])] }
    }

    @Test func presetHasNoAddressOrKey() throws {
        let connection = ServerConnection.onDevice()
        #expect(connection.isOnDevice)
        #expect(!connection.requiresAPIKey)
        #expect(connection.hostDescription == "this device")
        #expect(!APIStyle.networkStyles.contains(.onDevice))
        let decoded = try JSONDecoder().decode(ServerConnection.self, from: JSONEncoder().encode(connection))
        #expect(decoded.apiStyle == .onDevice)
    }

    @Test func providerIsWhatTheAppRegistered() async throws {
        ProviderFactory.registerOnDeviceProvider(nil)
        let unavailable = ProviderFactory.make(connection: .onDevice(), apiKey: nil)
        await #expect(throws: InferenceError.self) { _ = try await unavailable.listModels() }

        ProviderFactory.registerOnDeviceProvider { _ in StubProvider() }
        defer { ProviderFactory.registerOnDeviceProvider(nil) }
        #expect(ProviderFactory.hasOnDeviceProvider)
        let probe = await ServerProbe(connection: .onDevice(), apiKey: nil).probe()
        #expect(probe.status == .online)
        #expect(probe.capabilities.models.first?.supportsVision == true)
    }

    @Test func noCurlAndNoNetworkTest() async {
        let connection = ServerConnection.onDevice()
        #expect(CurlRenderer.examples(connection: connection, apiKey: nil, model: "m", settings: EffectiveSettings()).isEmpty)
        var last: [ConnectionTestStep] = []
        for await steps in ConnectionTester(connection: connection, apiKey: nil).run(.init()) { last = steps }
        #expect(!last.isEmpty)
        #expect(last.allSatisfy { $0.status == .skipped })
        #expect(ConnectionTester.summary(of: last).passed)
    }

    @Test func thinkingBecomesTemplateVariables() {
        let template = TemplateThinking(
            mechanism: .variable("enable_thinking"),
            options: [.init(label: "Off", value: false), .init(label: "On", value: true)],
            defaultLabel: "On"
        )
        let on = ThinkingRequest.templateContext(choice: "Off", template: template)
        #expect(on.variables == ["enable_thinking": false])
        #expect(on.systemPromptSuffix == nil)

        let level = ThinkingRequest.templateContext(choice: ThinkingLevel.high.rawValue, template: nil)
        #expect(level.variables["reasoning_effort"] == .string(ThinkingLevel.high.reasoningEffort))

        let none = ThinkingRequest.templateContext(choice: nil, template: template)
        #expect(none.variables.isEmpty)

        var settings = EffectiveSettings(thinkingTemplate: template)
        settings.thinking = "Off"
        #expect(settings.sentFields(apiStyle: .onDevice).thinking == ["template enable_thinking false"])
    }
}

@Suite("On-device model library")
struct LocalModelLibraryTests {
    @Test func catalogIDsAreUniqueAndSized() {
        let ids = LocalModelCatalog.entries.map(\.id)
        #expect(Set(ids).count == ids.count)
        #expect(LocalModelCatalog.entries.allSatisfy { $0.weightBytes > 0 && $0.repo.contains("/") })
        #expect(LocalModelCatalog.entry(id: "LiquidAI/LFM2.5-2.6B-MLX/4bit")?.subdirectory == "4bit")
        #expect(!ids.contains(LocalModelCatalog.appleModelID))
    }

    @Test func customIDs() {
        #expect(LocalModelEntry.custom("mlx-community/Qwen3.5-4B-4bit")?.id == "mlx-community/Qwen3.5-4B-4bit")
        #expect(LocalModelEntry.custom(" https://huggingface.co/mlx-community/Qwen3.5-4B-4bit/ ")?.repo == "mlx-community/Qwen3.5-4B-4bit")
        let variant = LocalModelEntry.custom("https://huggingface.co/LiquidAI/LFM2.5-2.6B-MLX/tree/main/4bit")
        #expect(variant?.repo == "LiquidAI/LFM2.5-2.6B-MLX")
        #expect(variant?.subdirectory == "4bit")
        #expect(LocalModelEntry.custom("not a repo") == nil)
        #expect(LocalModelEntry.custom("a/../b") == nil)
        #expect(LocalModelEntry.custom("one") == nil)
    }

    @Test func memoryFitOnA12GBPhone() {
        let available: Int64 = 6_100_000_000
        func fit(_ id: String) -> MemoryFit {
            MemoryFit.check(weightBytes: LocalModelCatalog.entry(id: id)!.weightBytes, availableBytes: available)
        }
        #expect(fit("mlx-community/Qwen3.5-4B-4bit") == .fits)
        #expect(fit("mlx-community/Qwen3.5-2B-4bit") == .fits)
        #expect(fit("LiquidAI/LFM2.5-8B-A1B-MLX-4bit") == .tooBig || fit("LiquidAI/LFM2.5-8B-A1B-MLX-4bit") == .tight)
        #expect(fit("mlx-community/Qwen3.5-9B-4bit") == .tooBig)
        #expect(MemoryFit.check(weightBytes: 0, availableBytes: available) == .fits)
    }

    @Test func treeParsingAndFileSelection() throws {
        let tree = Data("""
        [
          {"type":"file","path":".gitattributes","size":1570},
          {"type":"file","path":"README.md","size":10},
          {"type":"file","path":"chat_template.jinja","size":7756},
          {"type":"file","path":"config.json","size":3366},
          {"type":"file","path":"model.safetensors","size":134,"lfs":{"size":3034300695}},
          {"type":"file","path":"tokenizer.json","size":19989343},
          {"type":"file","path":"4bit/config.json","size":2202},
          {"type":"file","path":"4bit/model.safetensors","size":134,"lfs":{"size":1583152892}},
          {"type":"file","path":"8bit/model.safetensors","size":134,"lfs":{"size":2866086056}},
          {"type":"directory","path":"4bit"}
        ]
        """.utf8)
        let files = try HubFile.parseTree(tree)
        #expect(files.count == 9)
        #expect(files.first { $0.path == "model.safetensors" }?.size == 3_034_300_695)

        let top = HubFile.modelFiles(files, subdirectory: nil).map(\.path)
        #expect(top == ["chat_template.jinja", "config.json", "model.safetensors", "tokenizer.json"])

        let variant = HubFile.modelFiles(files, subdirectory: "4bit")
        #expect(variant.map(\.path) == ["4bit/config.json", "4bit/model.safetensors"])
        #expect(variant.map { $0.localPath(subdirectory: "4bit") } == ["config.json", "model.safetensors"])
    }

    @Test func modelConfig() {
        let vlm = LocalModelConfig.parse(Data(#"{"model_type":"qwen3_5","vision_config":{"depth":24},"text_config":{"max_position_embeddings":262144}}"#.utf8))
        #expect(vlm.modelType == "qwen3_5")
        #expect(vlm.hasVision)
        #expect(vlm.contextLength == 262_144)
        let llm = LocalModelConfig.parse(Data(#"{"model_type":"lfm2","max_position_embeddings":128000}"#.utf8))
        #expect(!llm.hasVision)
        #expect(llm.contextLength == 128_000)
        #expect(LocalModelConfig.parse(Data("nope".utf8)) == LocalModelConfig())
    }

    @Test func historyAsText() {
        let messages: [ChatMessage] = [
            .text(.system, "Be brief."),
            .text(.user, "Hi"),
            .text(.assistant, "Hello!"),
            .text(.user, "What is 2+2?"),
        ]
        let rendered = ChatHistoryText.render(messages)
        #expect(rendered.instructions == "Be brief.")
        #expect(rendered.prompt == "Conversation so far:\n\nUser: Hi\n\nAssistant: Hello!\n\nUser: What is 2+2?")
        #expect(ChatHistoryText.render([.text(.user, "Solo")]).prompt == "Solo")
        let long = [ChatMessage.text(.user, String(repeating: "a", count: 50)), .text(.assistant, "b"), .text(.user, "last")]
        #expect(ChatHistoryText.render(long, characterLimit: 20).prompt.hasPrefix("Conversation so far:\n\nAssistant: b"))
    }
}

@Suite("Generation defaults")
struct GenerationDefaultsTests {
    @Test func readsTheModelsDefaults() {
        let settings = GenerationDefaults.parse(Data(#"{"temperature":0.6,"top_p":0.95,"top_k":20,"min_p":0.0,"eos_token_id":[1,2]}"#.utf8))
        #expect(settings[.temperature] == .double(0.6))
        #expect(settings[.topP] == .double(0.95))
        #expect(settings[.topK] == .int(20))
        #expect(settings[.minP] == .double(0))
        #expect(settings[.repetitionPenalty] == nil)
        #expect(GenerationDefaults.parse(Data(#"{"do_sample":false,"temperature":0.7}"#.utf8))[.temperature] == .double(0))
        #expect(GenerationDefaults.parse(Data("x".utf8)).isEmpty)
    }
}
