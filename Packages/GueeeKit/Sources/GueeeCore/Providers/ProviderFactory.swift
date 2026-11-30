import Foundation

/// Picks the provider for a connection's API style.
public enum ProviderFactory {
    public static func make(connection: ServerConnection, apiKey: String?, http: HTTPClient = URLSessionHTTPClient.shared) -> InferenceProvider {
        switch connection.apiStyle {
        case .openAIChat:
            OpenAIChatProvider(connection: connection, apiKey: apiKey, http: http)
        case .anthropicMessages:
            AnthropicMessagesProvider(connection: connection, apiKey: apiKey, http: http)
        }
    }
}
