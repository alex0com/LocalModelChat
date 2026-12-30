import CoreImage
import Foundation
import GueeeCore
import MLXLMCommon

/// Runs a chat on a downloaded MLX model. The request is the same `ChatRequest` the network
/// providers get; the reply comes back as the same `StreamEvent`s, so the chat engine, thinking
/// split, tools and statistics work unchanged.
public struct MLXProvider: InferenceProvider {
    public var store: LocalModelStore
    public var runtime: MLXRuntime

    public init(store: LocalModelStore = .shared, runtime: MLXRuntime = .shared) {
        self.store = store
        self.runtime = runtime
    }

    public func makeURLRequest(_ request: ChatRequest) throws -> URLRequest {
        throw InferenceError.invalidRequest("On-device models don't use HTTP.")
    }

    public func listModels() async throws -> [RemoteModel] {
        await store.installed().map(\.remoteModel)
    }

    public func stream(_ request: ChatRequest) -> AsyncThrowingStream<StreamEvent, Error> {
        let store = self.store
        let runtime = self.runtime
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    guard let id = request.model, let model = await store.model(id: id) else {
                        throw LocalModelError.notInstalled(request.model ?? "")
                    }
                    let container = try await runtime.container(for: model)
                    try Task.checkCancellation()
                    continuation.yield(.started(completionID: nil, model: id))

                    let input = MLXRequestMapper.userInput(for: request)
                    let tools = input.tools
                    // The model's own defaults (generation_config.json), then what the user set.
                    var parameters = GenerateParameters()
                    MLXRequestMapper.apply(model.generationDefaults, to: &parameters)
                    MLXRequestMapper.apply(request.settings.sentSampling, to: &parameters)
                    let prepared = try await container.prepare(input: input)
                    let generation = try await container.generate(input: prepared, parameters: parameters, tools: tools)

                    var toolCalls = 0
                    var finish = FinishReason.stop
                    for await item in generation {
                        if Task.isCancelled { break }
                        switch item {
                        case .chunk(let text):
                            // Thinking arrives inside the text with its tags (<think>…</think>);
                            // the chat engine's reasoning splitter separates it.
                            continuation.yield(.contentDelta(text))
                        case .toolCall(let call):
                            continuation.yield(.toolCallDelta(
                                index: toolCalls,
                                id: call.id ?? "call_\(toolCalls)",
                                name: call.function.name,
                                argumentsFragment: MLXRequestMapper.argumentsJSON(call.function.arguments)
                            ))
                            toolCalls += 1
                        case .info(let info):
                            continuation.yield(.usage(TokenUsage(
                                promptTokens: info.totalPromptTokenCount,
                                completionTokens: info.generationTokenCount,
                                cachedTokens: info.cachedPromptTokenCount > 0 ? info.cachedPromptTokenCount : nil
                            )))
                            continuation.yield(.serverTimings(ServerTimings(
                                promptN: info.promptTokenCount,
                                promptMs: info.promptTime * 1000,
                                predictedN: info.generationTokenCount,
                                predictedMs: info.generateTime * 1000,
                                cacheN: info.cachedPromptTokenCount,
                                predictedPerSecond: info.tokensPerSecond
                            )))
                            finish = MLXRequestMapper.finishReason(info.stopReason)
                        default:
                            break
                        }
                    }
                    if Task.isCancelled {
                        continuation.yield(.finished(.cancelled))
                    } else {
                        continuation.yield(.finished(toolCalls > 0 ? .toolCalls : finish))
                    }
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish(throwing: InferenceError.cancelled)
                } catch let error as LocalModelError {
                    continuation.finish(throwing: InferenceError.server(error.localizedDescription))
                } catch {
                    continuation.finish(throwing: InferenceError.server(error.localizedDescription))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

/// Converts between Local Model Chat's request types and mlx-swift-lm's.
enum MLXRequestMapper {
    /// Messages (with images when the model sees them), tools and chat-template variables.
    static func userInput(for request: ChatRequest) -> UserInput {
        let thinking = ThinkingRequest.templateContext(choice: request.settings.thinking, template: request.settings.thinkingTemplate)
        var messages = request.messages
        if let suffix = thinking.systemPromptSuffix {
            if let index = messages.firstIndex(where: { $0.role == .system }) {
                messages[index].content.append(.text(suffix))
            } else {
                messages.insert(.text(.system, suffix), at: 0)
            }
        }
        let chat = messages.map { chatMessage($0, supportsVision: request.supportsVision) }
        let tools: [ToolSpec]? = request.tools.isEmpty ? nil : request.tools.compactMap { tool in
            anyValue(tool.openAIJSON) as? [String: any Sendable]
        }
        let context: [String: any Sendable]? = thinking.variables.isEmpty ? nil : thinking.variables.mapValues(anyValue)
        return UserInput(chat: chat, tools: tools, additionalContext: context)
    }

    static func chatMessage(_ message: ChatMessage, supportsVision: Bool) -> Chat.Message {
        let text = message.text
        switch message.role {
        case .system:
            return .system(text)
        case .user:
            let images: [UserInput.Image] = supportsVision ? message.content.compactMap { part in
                guard case .image(let data, _) = part, let image = CIImage(data: data) else { return nil }
                return UserInput.Image.ciImage(image, label: nil)
            } : []
            return .user(text, images: images)
        case .assistant:
            let calls: [MLXLMCommon.ToolCall] = message.toolCalls.map { call in
                let arguments = (try? GueeeCore.JSONValue.parse(call.arguments))?.objectValue?.mapValues(anyValue) ?? [:]
                return MLXLMCommon.ToolCall(function: .init(name: call.name, arguments: arguments), id: call.id)
            }
            return .assistant(text, toolCalls: calls.isEmpty ? nil : calls)
        case .tool:
            return .tool(text, id: message.toolCallID)
        }
    }

    /// Sampling values the user set; the model's `generation_config.json` supplies the rest.
    static func apply(_ sampling: SamplingSettings, to parameters: inout GenerateParameters) {
        for (key, value) in sampling.values {
            switch key {
            case .temperature: if let v = value.doubleValue { parameters.temperature = Float(v) }
            case .topP: if let v = value.doubleValue { parameters.topP = Float(v) }
            case .topK: if let v = value.doubleValue { parameters.topK = Int(v) }
            case .minP: if let v = value.doubleValue { parameters.minP = Float(v) }
            case .maxTokens: if let v = value.doubleValue, v > 0 { parameters.maxTokens = Int(v) }
            case .repetitionPenalty: if let v = value.doubleValue { parameters.repetitionPenalty = Float(v) }
            case .presencePenalty: if let v = value.doubleValue { parameters.presencePenalty = Float(v) }
            case .frequencyPenalty: if let v = value.doubleValue { parameters.frequencyPenalty = Float(v) }
            case .seed: if let v = value.doubleValue, v >= 0 { parameters.seed = UInt64(v) }
            case .stop: break // Stop strings belong to the model configuration in MLX.
            }
        }
    }

    static func finishReason(_ reason: GenerateStopReason) -> FinishReason {
        switch reason {
        case .length: .length
        case .cancelled: .cancelled
        default: .stop
        }
    }

    static func argumentsJSON(_ arguments: [String: MLXLMCommon.JSONValue]) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(arguments)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }

    /// A JSON value as the plain Swift values chat templates read.
    static func anyValue(_ value: GueeeCore.JSONValue) -> any Sendable {
        switch value {
        case .null: return String?.none
        case .bool(let bool): return bool
        case .int(let int): return int
        case .double(let double): return double
        case .string(let string): return string
        case .array(let array): return array.map(anyValue)
        case .object(let object): return object.mapValues(anyValue)
        }
    }
}
