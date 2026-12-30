import Foundation
import Testing
@testable import GueeeCore

let server = ServerConnection.openAICompatible(baseURL: URL(string: "http://192.168.1.20:8000")!)

func settings(_ sampling: [SamplingKey: SamplingValue] = [:], thinking: String? = nil, template: TemplateThinking? = nil, extra: JSONValue? = nil) -> EffectiveSettings {
    var result = EffectiveSettings(thinking: thinking, thinkingTemplate: template)
    for (key, value) in sampling { result.sampling[key] = ResolvedValue(value: value, source: .chat) }
    result.extraBody = extra
    return result
}

func body(
    _ settings: EffectiveSettings,
    on connection: ServerConnection = server,
    messages: [ChatMessage] = [.text(.user, "Hi")],
    tools: [ToolDefinition] = []
) throws -> JSONValue {
    try OpenAIRequestBuilder(connection: connection, apiKey: nil)
        .body(for: ChatRequest(model: "m", messages: messages, settings: settings, tools: tools))
}

/// Qwen3-style switch: `enable_thinking`, on by default.
let enableThinking = TemplateThinking(
    mechanism: .variable("enable_thinking"),
    options: [.init(label: "Off", value: .bool(false)), .init(label: "On", value: .bool(true))],
    defaultLabel: "On"
)

/// gpt-oss-style levels: `reasoning_effort`, also sent at the top level.
let reasoningEffort = TemplateThinking(
    mechanism: .variable("reasoning_effort"),
    options: ["low", "medium", "high"].map { .init(label: $0.capitalized, value: .string($0)) },
    defaultLabel: "Medium",
    sendTopLevel: true
)

@Suite("OpenAI request builder")
struct OpenAIRequestBuilderTests {
    @Test func samplingUsesStandardNames() throws {
        let result = try body(settings([.temperature: .double(0.6), .topK: .int(20), .repetitionPenalty: .double(1.05), .maxTokens: .int(512)]))
        #expect(result["temperature"] == .double(0.6))
        #expect(result["top_k"] == .int(20))
        #expect(result["repetition_penalty"] == .double(1.05))
        #expect(result["max_tokens"] == .int(512))
        #expect(result["stream_options"]?["include_usage"] == true)
    }

    @Test func unsetValuesAreNotSent() throws {
        let result = try body(settings())
        for key in SamplingKey.allCases { #expect(result[key.rawValue] == nil) }
        #expect(result["reasoning_effort"] == nil)
        #expect(result["chat_template_kwargs"] == nil)
    }

    @Test func openAIUsesMaxCompletionTokens() throws {
        let result = try body(settings([.maxTokens: .int(100)]), on: .openAI())
        #expect(result["max_completion_tokens"] == .int(100))
        #expect(result["max_tokens"] == nil)
    }

    @Test func storedLlamaCppNamesStillLoad() throws {
        let data = Data(#"{"repeat_penalty": 1.1, "typ_p": 0.9, "temperature": 0.7}"#.utf8)
        let decoded = try JSONDecoder().decode(SamplingSettings.self, from: data)
        #expect(decoded[.repetitionPenalty] == .double(1.1))
        #expect(decoded[.temperature] == .double(0.7))
        #expect(decoded.values.count == 2, "keys Local Model Chat no longer offers are dropped")
    }

    @Test func standardLevelsSendReasoningEffort() throws {
        #expect(try body(settings(thinking: "off"))["reasoning_effort"] == "none")
        #expect(try body(settings(thinking: "high"))["reasoning_effort"] == "high")
        #expect(try body(settings(thinking: "high"))["chat_template_kwargs"] == nil)
    }

    @Test func templateVariableGoesToChatTemplateKwargs() throws {
        let off = try body(settings(thinking: "Off", template: enableThinking))
        #expect(off["chat_template_kwargs"]?["enable_thinking"] == false)
        #expect(off["reasoning_effort"] == nil)
        let none = try body(settings(thinking: nil, template: enableThinking))
        #expect(none["chat_template_kwargs"] == nil, "no choice sends nothing; the template's default applies")
    }

    @Test func reasoningEffortTemplateAlsoSendsTopLevel() throws {
        let result = try body(settings(thinking: "High", template: reasoningEffort))
        #expect(result["chat_template_kwargs"]?["reasoning_effort"] == "high")
        #expect(result["reasoning_effort"] == "high")
    }

    @Test func budgetTemplateSendsNumbers() throws {
        let budget = TemplateThinking(mechanism: .variable("thinking_budget"), options: [.init(label: "Off", value: .int(0)), .init(label: "4096 tokens", value: .int(4096))])
        #expect(try body(settings(thinking: "4096 tokens", template: budget))["chat_template_kwargs"]?["thinking_budget"] == .int(4096))
    }

    @Test func promptSwitchAppendsToTheSystemPrompt() throws {
        let template = TemplateThinking(mechanism: .promptSwitch, options: [.init(label: "Off", value: "/no_think"), .init(label: "On", value: "/think")])
        let withSystem = try body(settings(thinking: "Off", template: template), messages: [.text(.system, "Be brief."), .text(.user, "Hi")])
        #expect(withSystem["messages"]?[0]?["content"]?.stringValue?.hasSuffix("/no_think") == true)
        let withoutSystem = try body(settings(thinking: "On", template: template))
        #expect(withoutSystem["messages"]?[0]?["role"] == "system")
        #expect(withoutSystem["messages"]?[0]?["content"] == "/think")
    }

    @Test func choiceTheTemplateDoesntOfferSendsNothing() throws {
        let result = try body(settings(thinking: "high", template: enableThinking))
        #expect(result["chat_template_kwargs"] == nil)
        #expect(result["reasoning_effort"] == nil)
    }

    @Test func extraJSONMergesDeeply() throws {
        let extra: JSONValue = ["chat_template_kwargs": ["custom": 1], "seed": 7]
        let result = try body(settings(thinking: "Off", template: enableThinking, extra: extra))
        #expect(result["chat_template_kwargs"]?["custom"] == .int(1))
        #expect(result["chat_template_kwargs"]?["enable_thinking"] == false)
        #expect(result["seed"] == .int(7))
    }

    @Test func messagesWithImagesToolsAndReasoning() throws {
        let image = ChatMessage(role: .user, content: [.text("look"), .image(data: Data([1, 2, 3]), mimeType: "image/png")])
        let call = ToolCall(id: "call_1", name: "echo", arguments: "{\"text\":\"a\"}")
        let assistant = ChatMessage(role: .assistant, content: [.text("")], reasoning: "thought", toolCalls: [call])
        let tool = ChatMessage(role: .tool, content: [.text("a")], toolCallID: "call_1")

        let messages = try body(settings(), messages: [image, assistant, tool])["messages"]?.arrayValue ?? []
        #expect(messages[0]["content"]?[1]?["image_url"]?["url"]?.stringValue?.hasPrefix("data:image/png;base64,") == true)
        #expect(messages[1]["reasoning_content"] == "thought")
        #expect(messages[1]["content"] == .null)
        #expect(messages[1]["tool_calls"]?[0]?["function"]?["name"] == "echo")
        #expect(messages[2]["tool_call_id"] == "call_1")

        let openAI = try body(settings(), on: .openAI(), messages: [assistant])["messages"]?.arrayValue ?? []
        #expect(openAI[0]["reasoning_content"] == nil, "OpenAI rejects fields it doesn't know")
    }

    @Test func imagesDroppedWithoutVision() throws {
        let image = ChatMessage(role: .user, content: [.text("look"), .image(data: Data([1]), mimeType: "image/png")])
        let result = try OpenAIRequestBuilder(connection: server, apiKey: nil)
            .body(for: ChatRequest(model: "m", messages: [image], supportsVision: false))
        #expect(result["messages"]?[0]?["content"] == "look")
    }

    @Test func tools() throws {
        let result = try body(settings(), tools: [CurlRenderer.exampleTool])
        #expect(result["tools"]?[0]?["function"]?["name"] == "get_current_time")
    }

    @Test func headersAndURL() throws {
        var connection = ServerConnection.openAICompatible(baseURL: URL(string: "http://host:9000")!)
        connection.extraHeaders = ["X-Test": "1"]
        let request = try OpenAIRequestBuilder(connection: connection, apiKey: "secret").urlRequest(for: ChatRequest(model: "m", messages: [.text(.user, "x")]))
        #expect(request.url?.absoluteString == "http://host:9000/v1/chat/completions")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer secret")
        #expect(request.value(forHTTPHeaderField: "X-Test") == "1")
        #expect(request.value(forHTTPHeaderField: "Accept") == "text/event-stream")
    }
}

@Suite("Anthropic request builder")
struct AnthropicRequestBuilderTests {
    @Test func bodyShape() throws {
        let connection = ServerConnection.anthropic()
        let call = ToolCall(id: "toolu_1", name: "echo", arguments: "{\"text\":\"x\"}")
        let messages: [ChatMessage] = [
            .text(.system, "Be brief."),
            ChatMessage(role: .user, content: [.text("hi"), .image(data: Data([9]), mimeType: "image/jpeg")]),
            ChatMessage(role: .assistant, content: [.text("calling")], reasoning: "r", reasoningSignature: "sig", toolCalls: [call]),
            ChatMessage(role: .tool, content: [.text("x")], toolCallID: "toolu_1"),
        ]
        let effective = settings([.temperature: .double(0.5), .maxTokens: .int(1000)])
        let body = try AnthropicRequestBuilder(connection: connection, apiKey: "k").body(for: ChatRequest(model: "claude-test", messages: messages, settings: effective))
        #expect(body["system"] == "Be brief.")
        #expect(body["max_tokens"] == .int(1000))
        #expect(body["temperature"] == .double(0.5))
        let wire = body["messages"]?.arrayValue ?? []
        #expect(wire.count == 3)
        #expect(wire[0]["content"]?[1]?["source"]?["media_type"] == "image/jpeg")
        #expect(wire[1]["content"]?[0]?["type"] == "thinking")
        #expect(wire[1]["content"]?[2]?["input"]?["text"] == "x")
        #expect(wire[2]["role"] == "user")
        #expect(wire[2]["content"]?[0]?["type"] == "tool_result")

        var thinking = effective
        thinking.thinking = "high"
        let withThinking = try AnthropicRequestBuilder(connection: connection, apiKey: "k").body(for: ChatRequest(model: "claude-test", messages: messages, settings: thinking))
        #expect(withThinking["thinking"]?["budget_tokens"] == .int(16384))
        #expect(withThinking["temperature"] == nil)
        #expect((withThinking["max_tokens"]?.intValue ?? 0) > 16384)
    }

    @Test func headers() throws {
        let request = try AnthropicRequestBuilder(connection: .anthropic(), apiKey: "k").urlRequest(for: ChatRequest(model: "c", messages: [.text(.user, "x")]))
        #expect(request.value(forHTTPHeaderField: "x-api-key") == "k")
        #expect(request.value(forHTTPHeaderField: "anthropic-version") == "2023-06-01")
        #expect(request.url?.path == "/v1/messages")
    }
}

@Suite("Settings resolver")
struct SettingsResolverTests {
    @Test func precedenceAndProvenance() throws {
        var connection = server
        connection.sampling[.topK] = .int(30)
        connection.sampling[.temperature] = .double(1.0)
        let resolver = SettingsResolver(
            connection: connection,
            workspace: SettingsOverrides(sampling: SamplingSettings([.minP: .double(0.1), .temperature: .double(0.7)])),
            chat: SettingsOverrides(sampling: SamplingSettings([.temperature: .double(0.2)]))
        )
        let effective = try resolver.resolve()
        #expect(effective[.temperature]?.value == .double(0.2))
        #expect(effective[.temperature]?.source == .chat)
        #expect(effective[.minP]?.source == .workspace)
        #expect(effective[.topK]?.source == .connection)
        #expect(effective[.topP] == nil, "nothing set anywhere: not sent")
        #expect(effective.sentSampling.values.count == 3)
    }

    @Test func thinkingChoiceFromChatThenModel() throws {
        let resolver = SettingsResolver(
            connection: server,
            workspace: SettingsOverrides(thinking: "On"),
            chat: SettingsOverrides(thinking: "Off"),
            thinkingTemplate: enableThinking
        )
        let effective = try resolver.resolve()
        #expect(effective.thinking == "Off")
        #expect(effective.thinkingSource == .chat)

        let modelOnly = try SettingsResolver(connection: server, workspace: SettingsOverrides(thinking: "On"), thinkingTemplate: enableThinking).resolve()
        #expect(modelOnly.thinking == "On")
        #expect(modelOnly.thinkingSource == .workspace)
    }

    @Test(arguments: ["default", "max", "high"])
    func choicesTheModelDoesntOfferAreIgnored(choice: String) throws {
        let effective = try SettingsResolver(connection: server, chat: SettingsOverrides(thinking: choice), thinkingTemplate: enableThinking).resolve()
        #expect(effective.thinking == nil)
    }

    @Test func standardLevelsWithoutATemplate() throws {
        let effective = try SettingsResolver(connection: server, chat: SettingsOverrides(thinking: "medium")).resolve()
        #expect(effective.thinking == "medium")
        #expect(effective.thinkingMenu.items.map(\.label) == ["Off", "Low", "Medium", "High"])
        #expect(try SettingsResolver(connection: server, chat: SettingsOverrides(thinking: "On")).resolve().thinking == nil)
    }

    @Test func menuComesFromTheTemplate() {
        let menu = ThinkingMenu(template: reasoningEffort)
        #expect(menu.items.map(\.label) == ["Low", "Medium", "High"])
        #expect(menu.defaultLabel == "Medium")
        #expect(ThinkingMenu(template: TemplateThinking(mechanism: .none, startsOpen: true)).isEmpty)
    }

    @Test func sentFieldsSummary() throws {
        var effective = settings([.temperature: .double(0.6)], thinking: "Off", template: enableThinking)
        let fields = effective.sentFields(apiStyle: .openAIChat)
        #expect(fields.thinking == ["chat_template_kwargs.enable_thinking false"])
        #expect(fields.sampling == ["temperature 0.6"])
        effective.thinking = nil
        #expect(effective.sentFields(apiStyle: .openAIChat).thinking.isEmpty)
    }

    @Test func systemPromptAndExtraJSON() throws {
        var connection = server
        connection.systemPrompt = "Server prompt"
        connection.extraBodyJSON = "{\"a\": 1, \"nested\": {\"x\": 1}}"
        let resolver = SettingsResolver(
            connection: connection,
            workspace: SettingsOverrides(systemPrompt: "Model prompt", extraBodyJSON: "{\"nested\": {\"y\": 2}}"),
            chat: SettingsOverrides(extraBodyJSON: "{\"a\": 3}")
        )
        let effective = try resolver.resolve()
        #expect(effective.systemPrompt == "Model prompt")
        #expect(effective.systemPromptSource == .workspace)
        #expect(effective.extraBody == ["a": 3, "nested": ["x": 1, "y": 2]])
    }

    @Test func invalidExtraJSONThrows() {
        var connection = server
        connection.extraBodyJSON = "{not json"
        #expect(throws: SettingsError.self) {
            _ = try SettingsResolver(connection: connection).resolve()
        }
    }
}

@Suite("Saved data")
struct SavedDataTests {
    @Test func serverSavedWithAnEngineStillLoads() throws {
        let json = """
        {"id": "\(UUID().uuidString)", "name": "Mac", "engine": "llamaCpp", "apiStyle": "openAIChat",
         "baseURL": "http://192.168.1.20:8080", "apiPrefix": "/v1", "extraHeaders": {}, "profileID": "qwen3",
         "defaultsPolicy": "serverFirst", "sampling": {"temperature": 0.6, "dry_base": 1.75},
         "thinking": {"level": "default"}, "requestTimeout": 600, "createdAt": 0, "updatedAt": 0}
        """
        let connection = try JSONDecoder().decode(ServerConnection.self, from: Data(json.utf8))
        #expect(connection.name == "Mac")
        #expect(connection.apiStyle == .openAIChat)
        #expect(connection.sampling.values == [.temperature: .double(0.6)])
    }

    @Test func overridesSavedWithOldThinkingLevelsStillLoad() throws {
        let overrides = try JSONDecoder().decode(SettingsOverrides.self, from: Data(#"{"sampling": {}, "thinking": "default", "profileSampling": true}"#.utf8))
        #expect(overrides.thinking == "default")
        let effective = try SettingsResolver(connection: server, chat: overrides).resolve()
        #expect(effective.thinking == nil)
    }
}

@Suite("Model lists")
struct ModelListTests {
    @Test func parsedModelsAreSortedByID() throws {
        let json = """
        {"data": [
            {"id": "google/gemini-4-hydrogen"}, {"id": "baidu/ernie-5.5-flash-preview:free"},
            {"id": "liquid/lfm-3-12b"}, {"id": "Anthropic/claude-fable-5.2"},
            {"id": "liquid/lfm-3-1.7b"}, {"id": "anthropic/claude-fable-5.2:batch"}
        ]}
        """
        let ids = try ModelListParser.parse(Data(json.utf8)).map(\.id)
        #expect(ids == [
            "Anthropic/claude-fable-5.2", "anthropic/claude-fable-5.2:batch", "baidu/ernie-5.5-flash-preview:free",
            "google/gemini-4-hydrogen", "liquid/lfm-3-1.7b", "liquid/lfm-3-12b",
        ])
    }

    @Test func contextAndImagesFromTheList() throws {
        let json = """
        {"data": [
            {"id": "a", "max_model_len": 200000, "capabilities": {"image": true}},
            {"id": "b", "context_length": 32768, "architecture": {"input_modalities": ["text"]}},
            {"id": "c"}
        ]}
        """
        let models = try ModelListParser.parse(Data(json.utf8))
        #expect(models[0].contextLength == 200_000)
        #expect(models[0].supportsVision == true)
        #expect(models[1].contextLength == 32768)
        #expect(models[1].supportsVision == false)
        #expect(models[2].supportsVision == nil)
    }

    @Test func automaticChoiceNeverPicksByPosition() {
        let many = [RemoteModel(id: "a/one"), RemoteModel(id: "b/two"), RemoteModel(id: "c/three")]
        #expect(AutomaticModelChoice.choose(from: many) == nil)
        #expect(AutomaticModelChoice.choose(from: many, preferred: "b/two") == "b/two")
        #expect(AutomaticModelChoice.choose(from: many, preferred: "z/missing") == nil)
        #expect(AutomaticModelChoice.choose(from: [RemoteModel(id: "only")]) == "only")
        #expect(AutomaticModelChoice.choose(from: []) == nil)
    }

    @Test func shortNameOrderFollowsTheShownName() {
        let ids = ["meta/muse-ember", "anthropic/claude-fable-5.2", "zeta/claude-fable-5.2", "qwen3.8-27b.gguf", "google/gemini-4-carbon"]
        #expect(ModelNameFormatter.sortedByShortName(ids) == [
            "anthropic/claude-fable-5.2", "zeta/claude-fable-5.2", "google/gemini-4-carbon", "meta/muse-ember", "qwen3.8-27b.gguf",
        ])
    }

    @Test func appleModelHasItsName() {
        #expect(ModelNameFormatter.shortName(LocalModelCatalog.appleModelID) == "Apple On-Device Model")
        #expect(ModelNameFormatter.shortName("mlx-community/Qwen3.5-4B-4bit") == "Qwen3.5-4B-4bit")
    }
}

@Suite("URLs and curl")
struct CurlAndURLTests {
    @Test func normalizeUserURLs() {
        #expect(URLBuilder.normalize("localhost:8080")?.base.absoluteString == "http://localhost:8080")
        #expect(URLBuilder.normalize("http://192.168.1.5:8000/v1")?.base.absoluteString == "http://192.168.1.5:8000")
        #expect(URLBuilder.normalize("http://host/v1/chat/completions")?.prefix == "/v1")
        #expect(URLBuilder.normalize("https://api.example.com/proxy/v1/")?.base.absoluteString == "https://api.example.com/proxy")
        #expect(URLBuilder.normalize("   ") == nil)
    }

    @Test func curlMasksKeyAndUsesHeredoc() throws {
        let request = try OpenAIRequestBuilder(connection: .openAI(), apiKey: "sk-real").urlRequest(for: ChatRequest(model: "gpt", messages: [.text(.user, "it's")]))
        let masked = CurlRenderer.render(request)
        #expect(masked.contains("\"Authorization: Bearer $GUEEE_API_KEY\""))
        #expect(!masked.contains("sk-real"))
        #expect(masked.contains("<<'JSON'"))
        #expect(masked.contains("-N"))
        #expect(CurlRenderer.render(request, revealKey: true).contains("sk-real"))
    }

    @Test func examples() {
        let ids = CurlRenderer.examples(connection: server, apiKey: nil, model: "m", settings: EffectiveSettings()).map(\.id)
        #expect(ids.contains("models") && ids.contains("chat") && ids.contains("thinking-off") && ids.contains("thinking-high"))
        let qwen = CurlRenderer.examples(connection: server, apiKey: nil, model: "m", settings: settings(template: enableThinking)).map(\.id)
        #expect(qwen.contains("thinking-Off") && qwen.contains("thinking-On"))
        let openai = CurlRenderer.examples(connection: .openAI(), apiKey: nil, model: "m", settings: EffectiveSettings())
        #expect(openai.first { $0.id == "models" }?.command.contains("$GUEEE_API_KEY") == true)
    }
}
