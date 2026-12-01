import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Picks the provider for a connection's API style.
public enum ProviderFactory {
    public static func make(connection: ServerConnection, apiKey: String?, http: HTTPClient = URLSessionHTTPClient.shared) -> InferenceProvider {
        switch connection.apiStyle {
        case .openAIChat:
            OpenAIChatProvider(connection: connection, apiKey: apiKey, http: http)
        case .anthropicMessages:
            AnthropicMessagesProvider(connection: connection, apiKey: apiKey, http: http)
        case .onDevice:
            OnDeviceProviderRegistry.shared.make(connection) ?? UnavailableOnDeviceProvider()
        }
    }

    /// Registers the provider for on-device models. The app does this at launch; the package
    /// that runs models (MLX, Foundation Models) can't be a dependency of GueeeCore, because it
    /// doesn't build on Linux.
    public static func registerOnDeviceProvider(_ make: (@Sendable (ServerConnection) -> InferenceProvider)?) {
        OnDeviceProviderRegistry.shared.set(make)
    }

    public static var hasOnDeviceProvider: Bool { OnDeviceProviderRegistry.shared.isRegistered }
}

final class OnDeviceProviderRegistry: @unchecked Sendable {
    static let shared = OnDeviceProviderRegistry()
    private let lock = NSLock()
    private var factory: (@Sendable (ServerConnection) -> InferenceProvider)?

    func set(_ factory: (@Sendable (ServerConnection) -> InferenceProvider)?) {
        lock.withLock { self.factory = factory }
    }

    func make(_ connection: ServerConnection) -> InferenceProvider? {
        lock.withLock { factory }.map { $0(connection) }
    }

    var isRegistered: Bool { lock.withLock { factory != nil } }
}

/// Used when no on-device provider is registered (tests, Linux).
struct UnavailableOnDeviceProvider: InferenceProvider {
    static let error = InferenceError.invalidRequest("On-device models aren't available in this build.")

    func makeURLRequest(_ request: ChatRequest) throws -> URLRequest { throw Self.error }

    func stream(_ request: ChatRequest) -> AsyncThrowingStream<StreamEvent, Error> {
        AsyncThrowingStream { $0.finish(throwing: Self.error) }
    }

    func listModels() async throws -> [RemoteModel] { throw Self.error }
}
