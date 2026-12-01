import Foundation

/// The wire protocol a server speaks.
public enum APIStyle: String, Codable, Sendable, CaseIterable, Hashable {
    /// `POST /v1/chat/completions`: OpenAI and every OpenAI-compatible server.
    case openAIChat
    /// `POST /v1/messages`: Anthropic's API.
    case anthropicMessages
    /// Models that run on this device (MLX, Apple's on-device model). No HTTP; the app registers
    /// the provider with `ProviderFactory.registerOnDeviceProvider(_:)`.
    case onDevice

    public var label: String {
        switch self {
        case .openAIChat: "OpenAI-compatible"
        case .anthropicMessages: "Anthropic"
        case .onDevice: "On This Device"
        }
    }

    /// The styles a user can pick for a server they add (on-device is built in).
    public static let networkStyles: [APIStyle] = [.openAIChat, .anthropicMessages]
}
