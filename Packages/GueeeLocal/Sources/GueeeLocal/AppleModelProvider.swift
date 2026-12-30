import Foundation
import GueeeCore
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Apple's built-in on-device model, through the Foundation Models framework. No download; it
/// needs a device that supports Apple Intelligence, with Apple Intelligence turned on.
///
/// The model takes one prompt, so the chat is rendered as text (`ChatHistoryText`) with the
/// system prompt as the session's instructions. Tools and images aren't sent.
public struct AppleModelProvider: InferenceProvider {
    public static let modelID = LocalModelCatalog.appleModelID

    public init() {}

    /// `nil` when the model can be used, otherwise why not.
    public static var unavailableReason: String? {
        #if canImport(FoundationModels)
        switch SystemLanguageModel.default.availability {
        case .available:
            return nil
        case .unavailable(.deviceNotEligible):
            return "This device doesn't support Apple Intelligence."
        case .unavailable(.appleIntelligenceNotEnabled):
            return "Turn on Apple Intelligence in Settings to use Apple's model."
        case .unavailable(.modelNotReady):
            return "Apple's model is still downloading. Try again later."
        case .unavailable:
            return "Apple's model isn't available right now."
        }
        #else
        return "Apple's model needs the Foundation Models framework."
        #endif
    }

    public static var isAvailable: Bool { unavailableReason == nil }

    public func makeURLRequest(_ request: ChatRequest) throws -> URLRequest {
        throw InferenceError.invalidRequest("On-device models don't use HTTP.")
    }

    public func listModels() async throws -> [RemoteModel] {
        guard Self.isAvailable else { return [] }
        return [RemoteModel(id: Self.modelID, ownedBy: "Apple", contextLength: 4096, inputModalities: ["text"])]
    }

    public func stream(_ request: ChatRequest) -> AsyncThrowingStream<StreamEvent, Error> {
        AsyncThrowingStream { continuation in
            #if canImport(FoundationModels)
            let task = Task {
                if let reason = Self.unavailableReason {
                    continuation.finish(throwing: InferenceError.server(reason))
                    return
                }
                let (instructions, prompt) = ChatHistoryText.render(request.messages)
                let session = LanguageModelSession(model: SystemLanguageModel.default, instructions: instructions)
                var options = GenerationOptions()
                if let temperature = request.settings.sentSampling[.temperature]?.doubleValue {
                    options.temperature = temperature
                }
                if let maxTokens = request.settings.sentSampling[.maxTokens]?.doubleValue, maxTokens > 0 {
                    options.maximumResponseTokens = Int(maxTokens)
                }
                continuation.yield(.started(completionID: nil, model: Self.modelID))
                var sent = ""
                do {
                    for try await snapshot in session.streamResponse(to: prompt, options: options) {
                        if Task.isCancelled { break }
                        let text = snapshot.content
                        if text.hasPrefix(sent) {
                            let delta = String(text.dropFirst(sent.count))
                            if !delta.isEmpty { continuation.yield(.contentDelta(delta)) }
                        } else {
                            continuation.yield(.contentDelta(text))
                        }
                        sent = text
                    }
                    // Snapshots arrive every few tokens (or once), so counting deltas would be wrong.
                    if #available(iOS 26.4, macOS 26.4, *), !sent.isEmpty,
                       let completion = try? await SystemLanguageModel.default.tokenCount(for: sent) {
                        let promptTokens = try? await SystemLanguageModel.default.tokenCount(for: prompt)
                        var instructionTokens = 0
                        if let instructions, !instructions.isEmpty {
                            instructionTokens = (try? await SystemLanguageModel.default.tokenCount(for: Instructions(instructions))) ?? 0
                        }
                        continuation.yield(.usage(TokenUsage(promptTokens: promptTokens.map { $0 + instructionTokens }, completionTokens: completion)))
                    }
                    continuation.yield(.finished(Task.isCancelled ? .cancelled : .stop))
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish(throwing: InferenceError.cancelled)
                } catch {
                    continuation.finish(throwing: InferenceError.server(error.localizedDescription))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
            #else
            continuation.finish(throwing: InferenceError.server(Self.unavailableReason ?? ""))
            #endif
        }
    }
}
