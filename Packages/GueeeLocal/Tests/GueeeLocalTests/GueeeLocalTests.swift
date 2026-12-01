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
