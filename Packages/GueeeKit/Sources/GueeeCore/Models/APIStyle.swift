import Foundation

/// The wire protocol a server speaks.
public enum APIStyle: String, Codable, Sendable, CaseIterable, Hashable {
    /// `POST /v1/chat/completions`: OpenAI and every OpenAI-compatible server.
    case openAIChat
    /// `POST /v1/messages`: Anthropic's API.
    case anthropicMessages

    public var label: String {
        switch self {
        case .openAIChat: "OpenAI-compatible"
        case .anthropicMessages: "Anthropic"
        }
    }
}
