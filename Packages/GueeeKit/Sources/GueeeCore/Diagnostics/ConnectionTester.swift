import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct ConnectionTestStep: Identifiable, Sendable, Hashable {
    public enum Kind: String, Sendable, Hashable, CaseIterable {
        case reachability, auth, models, capabilities, chat, image, vision, toolCalling

        public var title: String {
            switch self {
            case .reachability: "Reachability"
            case .auth: "Authentication"
            case .models: "Models"
            case .capabilities: "Capabilities"
            case .chat: "Streaming chat"
            case .image: "Image generation"
            case .vision: "Vision"
            case .toolCalling: "Tool calling"
            }
        }
    }

    public enum Status: String, Sendable, Hashable {
        case pending, running, passed, warning, failed, skipped
    }

    public var id: Kind
    public var status: Status
    public var detail: String
    public var hint: String?
    public var durationMs: Double?
    /// The request as a curl command.
    public var request: String?
    /// A response excerpt.
    public var response: String?

    public var title: String { id.title }

    public init(id: Kind, status: Status = .pending, detail: String = "", hint: String? = nil, durationMs: Double? = nil, request: String? = nil, response: String? = nil) {
        self.id = id
        self.status = status
        self.detail = detail
        self.hint = hint
        self.durationMs = durationMs
        self.request = request
        self.response = response
    }
}

/// Runs the connection checks shown in the connection editor's **Test** tab.
public struct ConnectionTester: Sendable {
    public struct Options: Sendable {
        public var modelID: String?
        public var testVision: Bool
        public var testToolCalling: Bool
        /// The model's Image model switch (`Workspace.imageModel`); `nil` = decide from the server
        /// and the name.
        public var imageModel: Bool?

        public init(modelID: String? = nil, testVision: Bool = false, testToolCalling: Bool = false, imageModel: Bool? = nil) {
            self.modelID = modelID
            self.testVision = testVision
            self.testToolCalling = testToolCalling
            self.imageModel = imageModel
        }
    }

    public var connection: ServerConnection
    public var apiKey: String?
    public var http: HTTPClient

    public init(connection: ServerConnection, apiKey: String?, http: HTTPClient = URLSessionHTTPClient.shared) {
        self.connection = connection
        self.apiKey = apiKey
        self.http = http
    }

    /// Streams snapshots of all steps as they progress.
    public func run(_ options: Options) -> AsyncStream<[ConnectionTestStep]> {
        AsyncStream { continuation in
            let task = Task {
                await execute(options) { continuation.yield($0) }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    public static func summary(of steps: [ConnectionTestStep]) -> ConnectionTestSummary {
        let failed = steps.filter { $0.status == .failed }
        let warnings = steps.filter { $0.status == .warning }
        let message: String
        if let first = failed.first {
            message = "\(first.title): \(first.detail)"
        } else if !warnings.isEmpty {
            message = "Passed with \(warnings.count) warning\(warnings.count == 1 ? "" : "s")"
        } else {
            message = "All checks passed"
        }
        return ConnectionTestSummary(date: Date(), passed: failed.isEmpty, message: message)
    }

    private func execute(_ options: Options, publish: @Sendable ([ConnectionTestStep]) -> Void) async {
        var kinds: [ConnectionTestStep.Kind] = [.reachability, .auth, .models, .capabilities, .chat]
        if options.testVision { kinds.append(.vision) }
        if options.testToolCalling { kinds.append(.toolCalling) }
        var steps = kinds.map { ConnectionTestStep(id: $0) }
        if connection.isOnDevice {
            for index in steps.indices {
                steps[index].status = .skipped
                steps[index].detail = "On-device models don't use a network connection."
            }
            publish(steps)
            return
        }

        func update(_ kind: ConnectionTestStep.Kind, _ change: (inout ConnectionTestStep) -> Void) {
            guard let index = steps.firstIndex(where: { $0.id == kind }) else { return }
            change(&steps[index])
            publish(steps)
        }
        func skipRemaining(after kind: ConnectionTestStep.Kind, reason: String) {
            var skipping = false
            for index in steps.indices {
                if skipping, steps[index].status == .pending {
                    steps[index].status = .skipped
                    steps[index].detail = reason
                }
                if steps[index].id == kind { skipping = true }
            }
            publish(steps)
        }
        publish(steps)

        // 1. Reachability
        update(.reachability) { $0.status = .running }
        let reachURL = connection.apiURL("/models")
        var reachRequest = URLRequest(url: reachURL)
        reachRequest.timeoutInterval = 10
        RequestHeaders.apply(to: &reachRequest, connection: connection, apiKey: apiKey)
        let reachStart = MonotonicClock.now()
        var authStatus: Int?
        do {
            let (data, response) = try await http.data(for: reachRequest)
            let ms = (MonotonicClock.now() - reachStart) * 1000
            authStatus = response.statusCode
            update(.reachability) {
                $0.durationMs = ms
                $0.request = CurlRenderer.render(reachRequest)
                $0.response = "HTTP \(response.statusCode)\n" + String(decoding: data.prefix(1000), as: UTF8.self)
                $0.status = .passed
                $0.detail = "\(connection.hostDescription) answered in \(MetricsFormatter.duration(ms: ms))."
            }
        } catch {
            let mapped = InferenceError.from(error)
            update(.reachability) {
                $0.status = .failed
                $0.detail = mapped.localizedDescription
                $0.hint = mapped.recoverySuggestion
                $0.request = CurlRenderer.render(reachRequest)
            }
            skipRemaining(after: .reachability, reason: "Server not reachable")
            return
        }
        if Task.isCancelled { return }

        // 2–3. Auth + models
        update(.auth) { $0.status = .running }
        update(.models) { $0.status = .running }
        let provider = ProviderFactory.make(connection: connection, apiKey: apiKey, http: http)
        var models: [RemoteModel] = []
        do {
            models = try await provider.listModels()
            update(.auth) {
                $0.status = .passed
                $0.detail = (apiKey?.isEmpty ?? true) ? "No API key needed." : "API key accepted."
            }
            update(.models) {
                $0.status = models.isEmpty ? .warning : .passed
                $0.detail = models.isEmpty ? "The server listed no models." : "\(models.count) model\(models.count == 1 ? "" : "s"): " + models.prefix(4).map(\.displayName).joined(separator: ", ")
                if let wanted = options.modelID, !wanted.isEmpty, !models.contains(where: { $0.id == wanted }) {
                    $0.status = .warning
                    $0.detail += ". The selected model “\(wanted)” isn't in the list."
                }
            }
        } catch {
            let mapped = InferenceError.from(error)
            if case .http(let status, _) = mapped, status == 401 || status == 403 {
                update(.auth) {
                    $0.status = .failed
                    $0.detail = mapped.localizedDescription
                    $0.hint = mapped.recoverySuggestion
                }
                skipRemaining(after: .auth, reason: "Authentication failed")
                return
            }
            update(.auth) { $0.status = authStatus == 401 || authStatus == 403 ? .failed : .passed }
            update(.models) {
                $0.status = .warning
                $0.detail = "Couldn't list models: \(mapped.localizedDescription)"
            }
        }
        if Task.isCancelled { return }

        let modelID = options.modelID ?? models.first?.id

        // 4. Capabilities
        update(.capabilities) { $0.status = .running }
        let listed = models.first { $0.id == modelID }
        update(.capabilities) {
            var parts: [String] = []
            if let context = listed?.contextLength { parts.append("context \(MetricsFormatter.tokens(context))") }
            if let vision = listed?.supportsVision { parts.append(vision ? "images" : "no images") }
            $0.status = .passed
            $0.detail = parts.isEmpty ? "The model list doesn't say; the model's settings decide." : parts.joined(separator: " · ")
        }

        // 5. Image models: one small image instead of the chat checks.
        if ImageModelSupport.resolve(model: listed, override: options.imageModel, modelID: modelID, isOnDevice: connection.isOnDevice) != nil {
            if let index = steps.firstIndex(where: { $0.id == .chat }) { steps[index] = ConnectionTestStep(id: .image) }
            update(.image) { $0.status = .running }
            let client = ImageGenerationClient(connection: connection, apiKey: apiKey, http: http)
            let request = ImageRequest(model: modelID, prompt: "A red cube on a white table", options: ImageOptions(size: "512x512"))
            let started = MonotonicClock.now()
            let result: Result<[GeneratedImage], InferenceError>
            do {
                result = .success(try await client.generate(request))
            } catch {
                result = .failure(InferenceError.from(error))
            }
            update(.image) {
                $0.request = (try? client.makeURLRequest(request)).map { CurlRenderer.render($0) }
                $0.durationMs = (MonotonicClock.now() - started) * 1000
                switch result {
                case .failure(let error):
                    $0.status = .failed
                    $0.detail = error.localizedDescription
                    $0.hint = error.recoverySuggestion
                case .success(let images):
                    $0.status = .passed
                    let size = images.first.flatMap { image in image.pixelWidth.map { "\($0)×\(image.pixelHeight ?? 0)" } }
                    $0.detail = "\(images.count) image\(images.count == 1 ? "" : "s")" + (size.map { ", \($0)" } ?? "") + " in \(MetricsFormatter.duration(ms: $0.durationMs ?? 0))"
                }
            }
            for kind in [ConnectionTestStep.Kind.vision, .toolCalling] {
                update(kind) {
                    $0.status = .skipped
                    $0.detail = "Image models don't chat."
                }
            }
            return
        }

        // 5. Chat
        update(.chat) { $0.status = .running }
        // Room for a short thought: thinking models think even about "OK".
        var settings = EffectiveSettings()
        settings.sampling[.maxTokens] = ResolvedValue(value: .int(1024), source: .connection)
        let chatRequest = ChatRequest(model: modelID, messages: [.text(.user, "Reply with the single word OK.")], settings: settings)
        let chat = await runStream(provider: provider, request: chatRequest)
        update(.chat) {
            $0.request = (try? provider.makeURLRequest(chatRequest)).map { CurlRenderer.render($0) }
            switch chat {
            case .failure(let error):
                $0.status = .failed
                $0.detail = error.localizedDescription
                $0.hint = error.recoverySuggestion
            case .success(let outcome):
                $0.status = outcome.text.isEmpty && outcome.reasoning.isEmpty ? .warning : .passed
                var parts = ["“\(outcome.text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))”"]
                if let ttft = outcome.metrics.ttftMs { parts.append("TTFT \(MetricsFormatter.duration(ms: ttft))") }
                if let speed = outcome.metrics.generationSpeed { parts.append("\(MetricsFormatter.speed(speed.value)) tok/s") }
                if !outcome.reasoning.isEmpty { parts.append("reasoning detected (\(outcome.reasoningViaField ? "separate field" : "tags in content"))") }
                $0.detail = parts.joined(separator: " · ")
                $0.response = outcome.text
            }
        }

        // 6. Vision
        if options.testVision {
            update(.vision) { $0.status = .running }
            if listed?.supportsVision == false {
                update(.vision) {
                    $0.status = .skipped
                    $0.detail = "The server reports no vision support for this model."
                }
            } else {
                let message = ChatMessage(role: .user, content: [.text("What color is this image? Answer in one word."), .image(data: CurlRenderer.tinyPNG, mimeType: "image/png")])
                let request = ChatRequest(model: modelID, messages: [message], settings: settings)
                let result = await runStream(provider: provider, request: request)
                update(.vision) {
                    switch result {
                    case .failure(let error):
                        $0.status = .failed
                        $0.detail = error.localizedDescription
                        $0.hint = "Images need a model that takes them, and a server started with its vision part."
                    case .success(let outcome):
                        $0.status = .passed
                        $0.detail = "Answered: “\(outcome.text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))”"
                    }
                }
            }
        }

        // 7. Tool calling
        if options.testToolCalling {
            update(.toolCalling) { $0.status = .running }
            let request = ChatRequest(
                model: modelID,
                messages: [.text(.user, "What time is it in Tokyo right now? Use the get_current_time tool.")],
                settings: settings,
                tools: [CurlRenderer.exampleTool]
            )
            let result = await runStream(provider: provider, request: request)
            update(.toolCalling) {
                $0.request = (try? provider.makeURLRequest(request)).map { CurlRenderer.render($0) }
                switch result {
                case .failure(let error):
                    $0.status = .failed
                    $0.detail = error.localizedDescription
                    $0.hint = error.recoverySuggestion ?? "The server may need tool calling turned on for this model."
                case .success(let outcome):
                    if let call = outcome.toolCalls.first {
                        $0.status = .passed
                        $0.detail = "Called \(call.name)(\(call.arguments))"
                    } else {
                        $0.status = .warning
                        $0.detail = "The model answered without calling the tool."
                        $0.hint = "The server may not parse tool calls for this model."
                    }
                }
            }
        }
    }

    struct StreamOutcome: Sendable {
        var text: String
        var reasoning: String
        var reasoningViaField: Bool
        var toolCalls: [ToolCall]
        var metrics: GenerationMetrics
    }

    private func runStream(provider: InferenceProvider, request: ChatRequest) async -> Result<StreamOutcome, InferenceError> {
        var accumulator = StreamAccumulator(splitter: ReasoningSplitter())
        var viaField = false
        do {
            for try await event in provider.stream(request) {
                if case .reasoningDelta = event { viaField = true }
                _ = accumulator.apply(event)
            }
            let blocks = accumulator.blocks
            let reasoning = blocks.filter(\.isThinking).map(\.text).joined()
            return .success(StreamOutcome(
                text: accumulator.currentText,
                reasoning: reasoning,
                reasoningViaField: viaField,
                toolCalls: accumulator.finalizeToolCalls(),
                metrics: accumulator.metrics
            ))
        } catch {
            return .failure(InferenceError.from(error))
        }
    }
}
