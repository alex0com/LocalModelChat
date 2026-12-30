import Foundation
import GueeeCore
import MLXLMCommon
import Testing
@testable import GueeeLocal

@Suite("MLX request mapping")
struct MLXRequestMappingTests {
    @Test func messagesToolsAndThinking() throws {
        let template = TemplateThinking(
            mechanism: .variable("enable_thinking"),
            options: [.init(label: "Off", value: false), .init(label: "On", value: true)],
            defaultLabel: "On"
        )
        var settings = EffectiveSettings(thinkingTemplate: template)
        settings.thinking = "Off"
        let tool = ToolDefinition(name: "get_time", originalName: "get_time", description: "Current time",
                                  parameters: ["type": "object", "properties": [:]], sourceKind: .mcp, sourceID: "s", sourceName: "Clock")
        var assistant = ChatMessage.text(.assistant, "")
        assistant.toolCalls = [GueeeCore.ToolCall(id: "call_1", name: "get_time", arguments: #"{"zone":"UTC"}"#)]
        var result = ChatMessage.text(.tool, "12:00")
        result.toolCallID = "call_1"
        let request = ChatRequest(
            model: "m",
            messages: [.text(.system, "Be brief."), .text(.user, "Time?"), assistant, result],
            settings: settings,
            tools: [tool]
        )
        let input = MLXRequestMapper.userInput(for: request)
        guard case .chat(let chat) = input.prompt else {
            Issue.record("Expected a chat prompt")
            return
        }
        #expect(chat.map(\.role) == [.system, .user, .assistant, .tool])
        #expect(chat[0].content == "Be brief.")
        #expect(input.additionalContext?["enable_thinking"] as? Bool == false)
        #expect(input.tools?.count == 1)
        #expect((input.tools?.first?["type"] as? String) == "function")
    }

    @Test func promptSwitchGoesToTheSystemPrompt() {
        let template = TemplateThinking(mechanism: .promptSwitch, options: [.init(label: "Off", value: "/no_think")])
        var settings = EffectiveSettings(thinkingTemplate: template)
        settings.thinking = "Off"
        let input = MLXRequestMapper.userInput(for: ChatRequest(model: "m", messages: [.text(.user, "Hi")], settings: settings))
        guard case .chat(let chat) = input.prompt else { return }
        #expect(chat.first?.role == .system)
        #expect(chat.first?.content == "/no_think")
    }

    @Test func imagesOnlyForVisionModels() throws {
        let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==")!
        let message = ChatMessage(role: .user, content: [.text("What is this?"), .image(data: png, mimeType: "image/png")])
        #expect(MLXRequestMapper.chatMessage(message, supportsVision: true).images.count == 1)
        #expect(MLXRequestMapper.chatMessage(message, supportsVision: false).images.isEmpty)
    }

    @Test func samplingOnlyOverridesWhatIsSet() {
        var parameters = GenerateParameters()
        parameters.temperature = 0.7
        var sampling = SamplingSettings()
        sampling[.topK] = .int(20)
        sampling[.maxTokens] = .int(256)
        MLXRequestMapper.apply(sampling, to: &parameters)
        #expect(parameters.temperature == 0.7)
        #expect(parameters.topK == 20)
        #expect(parameters.maxTokens == 256)
    }

    @Test func finishAndArguments() {
        #expect(MLXRequestMapper.finishReason(.length) == .length)
        #expect(MLXRequestMapper.finishReason(.stop) == .stop)
        #expect(MLXRequestMapper.finishReason(.cancelled) == .cancelled)
        #expect(MLXRequestMapper.argumentsJSON(["b": .int(2), "a": .string("x")]) == #"{"a":"x","b":2}"#)
    }
}

@Suite("Model storage")
struct ModelStorageTests {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent("ModelStorageTests-\(UUID().uuidString)", isDirectory: true)
    var appStorage: URL { base.appendingPathComponent("App", isDirectory: true) }
    var shared: URL { base.appendingPathComponent("Shared", isDirectory: true) }

    /// A model folder: config, weights, optionally a marker and an index.
    func makeModel(_ folder: URL, marker: String? = nil, shards: [String] = ["model.safetensors"], indexed: [String]? = nil) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(#"{"model_type": "qwen3_5", "max_position_embeddings": 32768}"#.utf8).write(to: folder.appendingPathComponent("config.json"))
        for shard in shards { try Data(count: 1000).write(to: folder.appendingPathComponent(shard)) }
        if let indexed {
            let map = Dictionary(uniqueKeysWithValues: indexed.enumerated().map { ("layer\($0.offset)", $0.element) })
            try JSONSerialization.data(withJSONObject: ["weight_map": map]).write(to: folder.appendingPathComponent("model.safetensors.index.json"))
        }
        if let marker {
            let entry = LocalModelEntry(repo: "mlx-community/Marked-4bit", name: "Marked", summary: "", weightBytes: 0)
            let json: [String: Any] = ["entry": try JSONSerialization.jsonObject(with: JSONEncoder().encode(entry)), "installedAt": 0]
            try JSONSerialization.data(withJSONObject: json).write(to: folder.appendingPathComponent(marker))
        }
    }

    @Test func findsCopiedFoldersWithoutAMarker() async throws {
        defer { try? FileManager.default.removeItem(at: base) }
        try makeModel(shared.appendingPathComponent("mlx-community__Qwen3.5-0.8B-4bit"))
        try makeModel(shared.appendingPathComponent("someone/Tiny-MLX"))
        try makeModel(shared.appendingPathComponent("not-a-model"))
        try makeModel(shared.appendingPathComponent("localagent"), marker: ".localagent-model.json")
        let store = LocalModelStore(root: shared, appStorage: appStorage)
        let ids = Set(await store.installed().map(\.id))
        #expect(ids == ["mlx-community/Qwen3.5-0.8B-4bit", "someone/Tiny-MLX", "mlx-community/Marked-4bit"])
        #expect(await store.model(id: "mlx-community/Qwen3.5-0.8B-4bit")?.entry.name == "Qwen3.5 0.8B", "catalog entries keep their names")
    }

    @Test func skipsIncompleteFolders() async throws {
        defer { try? FileManager.default.removeItem(at: base) }
        try makeModel(shared.appendingPathComponent("org__Partial"), shards: ["model-00001.safetensors"], indexed: ["model-00001.safetensors", "model-00002.safetensors"])
        try makeModel(shared.appendingPathComponent("org__Complete"), shards: ["a.safetensors", "b.safetensors"], indexed: ["a.safetensors", "b.safetensors"])
        let downloading = shared.appendingPathComponent("org__Downloading")
        try makeModel(downloading)
        FileManager.default.createFile(atPath: downloading.appendingPathComponent(".gueee-downloading").path, contents: Data())
        let store = LocalModelStore(root: shared, appStorage: appStorage)
        #expect(await store.installed().map(\.id) == ["org/Complete"])
    }

    @Test func listsBothPlacesAndMovesAppModels() async throws {
        defer { try? FileManager.default.removeItem(at: base) }
        try makeModel(appStorage.appendingPathComponent("org__InApp"))
        try makeModel(shared.appendingPathComponent("org__Shared"))
        let store = LocalModelStore(appStorage: appStorage)
        #expect(await store.installed().map(\.id) == ["org/InApp"])
        await store.setRoot(shared)
        #expect(Set(await store.installed().map(\.id)) == ["org/InApp", "org/Shared"])
        #expect(await store.modelsInAppStorage().map(\.id) == ["org/InApp"])
        try await store.moveAppStorageModels { _, _ in }
        #expect(await store.modelsInAppStorage().isEmpty)
        #expect(FileManager.default.fileExists(atPath: shared.appendingPathComponent("org__InApp/config.json").path))
        #expect(!FileManager.default.fileExists(atPath: appStorage.appendingPathComponent("org__InApp").path))
        #expect(Set(await store.installed().map(\.id)) == ["org/InApp", "org/Shared"])
        await store.setRoot(nil)
        #expect(await store.installed().isEmpty)
    }
}

/// Downloads the smallest catalog model and chats with it. Needs a Mac with Apple silicon and
/// network access; run with `GUEEE_LOCAL_INTEGRATION=1 swift test`.
@Suite("On-device integration", .enabled(if: ProcessInfo.processInfo.environment["GUEEE_LOCAL_INTEGRATION"] == "1"))
struct OnDeviceIntegrationTests {
    @Test func downloadLoadAndChat() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("gueee-local-tests", isDirectory: true)
        let store = LocalModelStore(root: root)
        let entry = try #require(LocalModelCatalog.entry(id: "mlx-community/Qwen3.5-0.8B-4bit"))
        let installed = try await ModelDownloader(store: store).download(entry) { _ in }
        #expect(installed.weightBytes > 100_000_000)

        let provider = MLXProvider(store: store, runtime: MLXRuntime())
        #expect(try await provider.listModels().map(\.id) == [entry.id])
        var settings = EffectiveSettings()
        settings.thinking = ThinkingLevel.off.rawValue
        var text = ""
        var sawTimings = false
        for try await event in provider.stream(ChatRequest(model: entry.id, messages: [.text(.user, "Reply with the word OK.")], settings: settings)) {
            if case .contentDelta(let delta) = event { text += delta }
            if case .serverTimings = event { sawTimings = true }
        }
        #expect(!text.isEmpty)
        #expect(sawTimings)
    }
}
