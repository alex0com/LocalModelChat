import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import GueeeCore

/// End-to-end tests against `Tools/MockServer/mock_server.py` over real HTTP. The mock's
/// `--engine` only changes how it formats replies, so the generic client is checked against the
/// styles different servers use. Skipped when python3 isn't available.
@Suite("Mock server integration", .serialized, .enabled(if: RepoPaths.python != nil))
struct IntegrationTests {
    func connection(_ server: MockServerProcess) -> ServerConnection {
        var connection = ServerConnection.openAICompatible(baseURL: server.baseURL)
        connection.requestTimeout = 30
        return connection
    }

    @Test func streamsReasoningContentAndTimings() async throws {
        let server = try #require(MockServerProcess(engine: "llamacpp"))
        defer { server.stop() }
        let provider = OpenAIChatProvider(connection: connection(server), apiKey: nil)
        let events = try await collect(provider.stream(ChatRequest(model: "mock", messages: [.text(.user, "please think")])))
        #expect(events.reasoning.contains("think briefly"))
        #expect(events.content == "After thinking: **OK**.")
        #expect(events.contains { if case .serverTimings = $0 { return true } else { return false } })
        #expect(events.last == .finished(.stop))
    }

    @Test func vllmStyleReasoningAndUsage() async throws {
        let server = try #require(MockServerProcess(engine: "vllm"))
        defer { server.stop() }
        let provider = OpenAIChatProvider(connection: connection(server), apiKey: nil)
        let events = try await collect(provider.stream(ChatRequest(model: "mock", messages: [.text(.user, "think please")])))
        #expect(!events.reasoning.isEmpty)
        #expect(events.contains { if case .usage(let usage) = $0 { return usage.completionTokens != nil } else { return false } })
        let models = try await provider.listModels()
        #expect(models.first?.contextLength == 32768)
    }

    @Test func toolCallScenario() async throws {
        let server = try #require(MockServerProcess(engine: "llamacpp"))
        defer { server.stop() }
        let provider = OpenAIChatProvider(connection: connection(server), apiKey: nil)
        let request = ChatRequest(model: "mock", messages: [.text(.user, "use the tool please")], tools: [CurlRenderer.exampleTool])
        var accumulator = StreamAccumulator(splitter: ReasoningSplitter())
        for try await event in provider.stream(request) { _ = accumulator.apply(event) }
        let calls = accumulator.finalizeToolCalls()
        #expect(calls.first?.name == "get_current_time")
        #expect(calls.first?.parsedArguments == ["timezone": "Asia/Tokyo"])
        #expect(accumulator.finishReason == .toolCalls)
    }

    @Test func midStreamErrorSurfaces() async throws {
        let server = try #require(MockServerProcess(engine: "generic"))
        defer { server.stop() }
        let provider = OpenAIChatProvider(connection: connection(server), apiKey: nil)
        await #expect(throws: InferenceError.server("Mock server error in the middle of the stream")) {
            _ = try await collect(provider.stream(ChatRequest(model: "mock", messages: [.text(.user, "trigger an error now")])))
        }
    }

    @Test func httpErrorsAndAuth() async throws {
        let server = try #require(MockServerProcess(engine: "generic", extra: ["--api-key", "secret"]))
        defer { server.stop() }
        let unauthorized = OpenAIChatProvider(connection: connection(server), apiKey: "wrong")
        await #expect(throws: InferenceError.http(status: 401, message: "Invalid API key")) {
            _ = try await unauthorized.listModels()
        }
        let authorized = OpenAIChatProvider(connection: connection(server), apiKey: "secret")
        #expect(try await authorized.listModels().count == 1)
    }

    @Test func connectionRefused() async {
        var connection = ServerConnection.openAICompatible(baseURL: URL(string: "http://127.0.0.1:1")!)
        connection.requestTimeout = 5
        let provider = OpenAIChatProvider(connection: connection, apiKey: nil)
        do {
            _ = try await provider.listModels()
            Issue.record("expected an error")
        } catch let error as InferenceError {
            if case .connectionRefused = error {} else if case .network = error {} else { Issue.record("unexpected \(error)") }
            #expect(error.recoverySuggestion != nil || error.localizedDescription.isEmpty == false)
        } catch {
            Issue.record("unexpected \(error)")
        }
    }

    @Test func cancellationStopsQuickly() async throws {
        let server = try #require(MockServerProcess(engine: "llamacpp", extra: ["--tps", "40"]))
        defer { server.stop() }
        let provider = OpenAIChatProvider(connection: connection(server), apiKey: nil)
        let start = Date()
        let task = Task {
            var count = 0
            for try await event in provider.stream(ChatRequest(model: "mock", messages: [.text(.user, "long 4000")])) {
                if case .contentDelta = event { count += 1 }
            }
            return count
        }
        try await Task.sleep(nanoseconds: 300_000_000)
        task.cancel()
        let count = try await task.value
        #expect(count < 4000)
        #expect(Date().timeIntervalSince(start) < 5)
    }

    @Test func probeListsModels() async throws {
        let server = try #require(MockServerProcess(engine: "vllm"))
        defer { server.stop() }
        let probe = await ServerProbe(connection: connection(server), apiKey: nil).probe()
        #expect(probe.error == nil)
        #expect(probe.status == .online)
        #expect(probe.capabilities.models.map(\.id) == ["mock-qwen3-8b"])
        #expect(probe.capabilities.contextLength(for: "mock-qwen3-8b") == 32768)
    }

    @Test func probeReportsAnOfflineServer() async {
        var connection = ServerConnection.openAICompatible(baseURL: URL(string: "http://127.0.0.1:1")!)
        connection.requestTimeout = 5
        let probe = await ServerProbe(connection: connection, apiKey: nil).probe()
        if case .offline = probe.status {} else { Issue.record("expected offline, got \(probe.status)") }
    }

    @Test func connectionTesterPasses() async throws {
        let server = try #require(MockServerProcess(engine: "vllm", extra: ["--vision"]))
        defer { server.stop() }
        let tester = ConnectionTester(connection: connection(server), apiKey: nil)
        var last: [ConnectionTestStep] = []
        for await steps in tester.run(.init(modelID: "mock-qwen3-8b", testVision: true, testToolCalling: true)) {
            last = steps
        }
        let failures = last.filter { $0.status == .failed }
        #expect(failures.isEmpty, "\(failures.map { "\($0.title): \($0.detail)" })")
        #expect(last.first { $0.id == .toolCalling }?.status == .passed)
        #expect(last.first { $0.id == .vision }?.status == .passed)
        #expect(ConnectionTester.summary(of: last).passed)
    }

    @Test func connectionTesterMakesAnImageForImageModels() async throws {
        let server = try #require(MockServerProcess(engine: "llamacpp", extra: ["--image-model", "mock-image"]))
        defer { server.stop() }
        let tester = ConnectionTester(connection: connection(server), apiKey: nil)
        var last: [ConnectionTestStep] = []
        for await steps in tester.run(.init(modelID: "mock-image", testVision: true, testToolCalling: true)) { last = steps }
        #expect(!last.contains { $0.id == .chat })
        let image = try #require(last.first { $0.id == .image })
        #expect(image.status == .passed)
        #expect(image.detail.hasPrefix("1 image, 512×512"))
        #expect(last.first { $0.id == .vision }?.status == .skipped)
        #expect(last.first { $0.id == .toolCalling }?.status == .skipped)
    }

    @Test func connectionTesterReportsNoVision() async throws {
        let server = try #require(MockServerProcess(engine: "vllm"))
        defer { server.stop() }
        let tester = ConnectionTester(connection: connection(server), apiKey: nil)
        var last: [ConnectionTestStep] = []
        for await steps in tester.run(.init(testVision: true)) { last = steps }
        #expect(last.first { $0.id == .vision }?.status == .skipped)
    }

    @Test func anthropicProviderAgainstMock() async throws {
        let server = try #require(MockServerProcess(engine: "generic"))
        defer { server.stop() }
        var anthropic = ServerConnection.anthropic()
        anthropic.baseURL = server.baseURL
        anthropic.requestTimeout = 30
        let provider = AnthropicMessagesProvider(connection: anthropic, apiKey: "k")
        var settings = EffectiveSettings()
        settings.thinking = "low"
        let events = try await collect(provider.stream(ChatRequest(model: "claude-test", messages: [.text(.user, "hello")], settings: settings)))
        #expect(events.reasoning == "Thinking about it.")
        #expect(events.content == "Hello from the mock Anthropic API.")
        #expect(events.contains(.reasoningSignature("sig123")))
    }

    @Test func chatEngineEndToEnd() async throws {
        let server = try #require(MockServerProcess(engine: "llamacpp"))
        defer { server.stop() }
        let database = try AppDatabase.inMemory()
        let connection = connection(server)
        let workspace = Workspace(connectionID: connection.id, modelID: "mock-qwen3-8b")
        let conversation = Conversation(workspaceID: workspace.id)
        try await database.save(conversation)
        let user = Message(conversationID: conversation.id, parentID: nil, role: .user, blocks: [.text("Hello there")])
        try await database.save(user, workspaceID: workspace.id, indexText: true)
        let settings = try SettingsResolver(connection: connection).resolve()
        let engine = ChatEngine(store: database, delegate: ScriptedDelegate())
        let request = GenerationRequest(
            mode: .reply(parentID: user.id), workspaceID: workspace.id, conversation: conversation, messages: [user],
            connection: connection, apiKey: nil, modelID: workspace.modelID, settings: settings, supportsVision: false,
            options: GenerationOptions(titleMode: .firstLine)
        )
        var streamed = 0
        for await event in await engine.start(request) {
            if case .streaming = event { streamed += 1 }
        }
        #expect(streamed > 5)
        let stored = try await database.messages(conversationID: conversation.id)
        let reply = stored.first { $0.role == .assistant }
        #expect(reply?.text.contains("## Answer") == true)
        #expect(reply?.metrics?.generationSpeed != nil)
        #expect(try await database.conversation(id: conversation.id)?.title == "Hello there")
    }

    @Test func imageModelAgainstMock() async throws {
        let server = try #require(MockServerProcess(engine: "generic", extra: ["--image-model", "mock-image", "--api-key", "12345"]))
        defer { server.stop() }
        let connection = connection(server)
        let models = try await OpenAIChatProvider(connection: connection, apiKey: "12345").listModels()
        let image = try #require(models.first { $0.id == "mock-image" })
        #expect(image.usesImagesAPI == true)
        #expect(ImageModelSupport.resolve(model: image, override: nil, modelID: image.id) == ImageModelSupport(canEdit: true))
        #expect(models.first { $0.id != "mock-image" }?.usesImagesAPI == nil)

        let client = ImageGenerationClient(connection: connection, apiKey: "12345")
        let generated = try await client.generate(ImageRequest(model: "mock-image", prompt: "a red square", options: ImageOptions(size: "64x48", count: 2)))
        #expect(generated.count == 2)
        #expect(generated[0].pixelWidth == 64 && generated[0].pixelHeight == 48)
        let input = ImageInput(data: generated[0].data, mimeType: generated[0].mimeType, name: "square.png")
        let edited = try await client.generate(ImageRequest(model: "mock-image", prompt: "make it blue", images: [input], options: ImageOptions(size: "32x32")))
        #expect(edited.first?.pixelWidth == 32)
        #expect(edited.first?.data != generated[0].data)

        // Chat requests to the image model fail the way real servers fail.
        let chat = OpenAIChatProvider(connection: connection, apiKey: "12345")
        await #expect(throws: InferenceError.self) {
            _ = try await collect(chat.stream(ChatRequest(model: "mock-image", messages: [.text(.user, "hi")])))
        }
    }
}
