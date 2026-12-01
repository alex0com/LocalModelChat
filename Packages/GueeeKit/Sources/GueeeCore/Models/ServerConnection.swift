import Foundation

/// Reference to a secret stored outside the database (the Keychain on iOS).
public struct SecretRef: Codable, Sendable, Hashable {
    public var account: String

    public init(account: String) {
        self.account = account
    }

    public static func apiKey(for connectionID: UUID) -> SecretRef {
        SecretRef(account: "connection.\(connectionID.uuidString).apiKey")
    }
}

public struct ConnectionTestSummary: Codable, Sendable, Hashable {
    public var date: Date
    public var passed: Bool
    public var message: String

    public init(date: Date, passed: Bool, message: String) {
        self.date = date
        self.passed = passed
        self.message = message
    }
}

/// A saved server: an OpenAI-compatible or Anthropic endpoint. Each model used on it gets its own
/// workspace.
public struct ServerConnection: Identifiable, Codable, Sendable, Hashable {
    public var id: UUID
    public var name: String
    public var apiStyle: APIStyle
    /// Server root, e.g. `http://192.168.1.20:8000`.
    public var baseURL: URL
    /// API prefix appended for OpenAI/Anthropic routes, normally `/v1`.
    public var apiPrefix: String
    public var apiKeyRef: SecretRef?
    public var extraHeaders: [String: String]
    public var sampling: SamplingSettings
    public var systemPrompt: String?
    public var extraBodyJSON: String?
    public var supportsImages: Bool?
    public var supportsTools: Bool?
    public var requestTimeout: TimeInterval
    public var lastTest: ConnectionTestSummary?
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        name: String,
        apiStyle: APIStyle = .openAIChat,
        baseURL: URL,
        apiPrefix: String = "/v1",
        apiKeyRef: SecretRef? = nil,
        extraHeaders: [String: String] = [:],
        sampling: SamplingSettings = SamplingSettings(),
        systemPrompt: String? = nil,
        extraBodyJSON: String? = nil,
        supportsImages: Bool? = nil,
        supportsTools: Bool? = nil,
        requestTimeout: TimeInterval = 600,
        lastTest: ConnectionTestSummary? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.apiStyle = apiStyle
        self.baseURL = baseURL
        self.apiPrefix = apiPrefix
        self.apiKeyRef = apiKeyRef
        self.extraHeaders = extraHeaders
        self.sampling = sampling
        self.systemPrompt = systemPrompt
        self.extraBodyJSON = extraBodyJSON
        self.supportsImages = supportsImages
        self.supportsTools = supportsTools
        self.requestTimeout = requestTimeout
        self.lastTest = lastTest
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    /// OpenAI's own API.
    public static func openAI() -> ServerConnection {
        ServerConnection(name: "OpenAI", baseURL: URL(string: "https://api.openai.com")!)
    }

    /// Anthropic's API.
    public static func anthropic() -> ServerConnection {
        ServerConnection(name: "Anthropic", apiStyle: .anthropicMessages, baseURL: URL(string: "https://api.anthropic.com")!)
    }

    /// Any OpenAI-compatible server.
    public static func openAICompatible(name: String = "Server", baseURL: URL) -> ServerConnection {
        ServerConnection(name: name, baseURL: baseURL)
    }

    /// Placeholder address of the built-in on-device "server".
    public static let onDeviceBaseURL = URL(string: "gueee-device://local")!

    /// The built-in "server" for models that run on this device.
    public static func onDevice(name: String = "On This iPhone") -> ServerConnection {
        ServerConnection(name: name, apiStyle: .onDevice, baseURL: onDeviceBaseURL, apiPrefix: "", requestTimeout: 3600)
    }

    /// Models run on this device; there's no address, key or HTTP.
    public var isOnDevice: Bool { apiStyle == .onDevice }

    /// OpenAI's own API, which takes `max_completion_tokens` and rejects fields it doesn't know.
    public var isOpenAI: Bool { baseURL.host?.lowercased() == "api.openai.com" }

    /// Cloud APIs need a key; self-hosted servers usually don't.
    public var requiresAPIKey: Bool { isOpenAI || apiStyle == .anthropicMessages }

    /// "OpenAI", "Anthropic" or "OpenAI-compatible".
    public var kindLabel: String { isOpenAI ? "OpenAI" : apiStyle.label }

    /// Full URL for an API route such as `/chat/completions`.
    public func apiURL(_ path: String) -> URL {
        URLBuilder.join(baseURL, apiPrefix, path)
    }

    /// Host and port for display, e.g. `127.0.0.1:8080`.
    public var hostDescription: String {
        if isOnDevice { return "this device" }
        let host = baseURL.host ?? baseURL.absoluteString
        if let port = baseURL.port { return "\(host):\(port)" }
        return host
    }

    public var portDescription: String {
        if let port = baseURL.port { return ":\(port)" }
        return baseURL.host ?? ""
    }
}

public enum URLBuilder {
    /// Joins URL path components without doubling or dropping slashes.
    public static func join(_ base: URL, _ components: String...) -> URL {
        var string = base.absoluteString
        while string.hasSuffix("/") { string.removeLast() }
        for component in components where !component.isEmpty {
            var part = component
            while part.hasPrefix("/") { part.removeFirst() }
            while part.hasSuffix("/") { part.removeLast() }
            guard !part.isEmpty else { continue }
            string += "/" + part
        }
        return URL(string: string) ?? base
    }

    /// Splits a user-entered URL like `http://host:8080/v1` into a server root and an API prefix.
    public static func normalize(_ input: String, defaultPrefix: String = "/v1") -> (base: URL, prefix: String)? {
        var trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if !trimmed.contains("://") { trimmed = "http://" + trimmed }
        guard var components = URLComponents(string: trimmed), components.host != nil else { return nil }
        var path = components.path
        while path.hasSuffix("/") { path.removeLast() }
        var prefix = defaultPrefix
        for known in ["/v1/chat/completions", "/v1/completions", "/v1/messages", "/v1"] where path.hasSuffix(known) {
            path.removeLast(known.count)
            prefix = "/v1"
            break
        }
        components.path = path
        components.query = nil
        components.fragment = nil
        guard let url = components.url else { return nil }
        return (url, prefix)
    }
}
