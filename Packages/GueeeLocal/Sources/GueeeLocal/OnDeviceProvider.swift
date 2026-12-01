import Foundation
import GueeeCore

/// The provider behind the "On This iPhone" server: Apple's model for `apple.system`, MLX for
/// every downloaded model.
public struct OnDeviceProvider: InferenceProvider {
    public var mlx: MLXProvider
    public var apple: AppleModelProvider

    public init(mlx: MLXProvider = MLXProvider(), apple: AppleModelProvider = AppleModelProvider()) {
        self.mlx = mlx
        self.apple = apple
    }

    /// Makes on-device models available to the chat engine, the model picker and status checks.
    /// Call once at launch.
    public static func register() {
        ProviderFactory.registerOnDeviceProvider { _ in OnDeviceProvider() }
    }

    public func makeURLRequest(_ request: ChatRequest) throws -> URLRequest {
        throw InferenceError.invalidRequest("On-device models don't use HTTP.")
    }

    public func listModels() async throws -> [RemoteModel] {
        let apple = (try? await self.apple.listModels()) ?? []
        return apple + (try await mlx.listModels())
    }

    public func stream(_ request: ChatRequest) -> AsyncThrowingStream<StreamEvent, Error> {
        request.model == AppleModelProvider.modelID ? apple.stream(request) : mlx.stream(request)
    }
}
