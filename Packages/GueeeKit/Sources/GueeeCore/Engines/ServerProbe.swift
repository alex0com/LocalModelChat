import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Checks a server by listing its models (`GET /v1/models`).
public struct ServerProbe: Sendable {
    public var connection: ServerConnection
    public var apiKey: String?
    public var http: HTTPClient

    public init(connection: ServerConnection, apiKey: String?, http: HTTPClient = URLSessionHTTPClient.shared) {
        self.connection = connection
        self.apiKey = apiKey
        self.http = http
    }

    public struct Result: Sendable {
        public var capabilities: ServerCapabilities
        public var error: InferenceError?

        public var status: ServerStatus {
            if let error { return .offline(error.localizedDescription) }
            return capabilities.reachable ? .online : .offline("Not reachable")
        }
    }

    public func probe() async -> Result {
        do {
            let provider = ProviderFactory.make(connection: connection, apiKey: apiKey, http: http)
            let models = try await provider.listModels()
            return Result(capabilities: ServerCapabilities(reachable: true, models: models), error: nil)
        } catch {
            return Result(capabilities: ServerCapabilities(), error: .from(error))
        }
    }
}
