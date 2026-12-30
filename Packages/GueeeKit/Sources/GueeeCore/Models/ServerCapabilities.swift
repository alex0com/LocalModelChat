import Foundation

/// A model as listed by `GET /v1/models`.
public struct RemoteModel: Identifiable, Codable, Sendable, Hashable {
    public var id: String
    public var ownedBy: String?
    /// Context length, when the server lists it (`max_model_len`, `context_length`, …).
    public var contextLength: Int?
    /// Input types, when the server lists them (`image`, `text`, …).
    public var inputModalities: [String]?
    /// Whether the model answers through chat, when the server says (`capabilities.chat`, or
    /// text in `architecture.output_modalities`).
    public var supportsChat: Bool?
    /// Whether the model makes images, when the server says.
    public var generatesImages: Bool?
    /// Whether the model edits images, when the server says (`capabilities.image_edit`).
    public var editsImages: Bool?

    public init(
        id: String,
        ownedBy: String? = nil,
        contextLength: Int? = nil,
        inputModalities: [String]? = nil,
        supportsChat: Bool? = nil,
        generatesImages: Bool? = nil,
        editsImages: Bool? = nil
    ) {
        self.id = id
        self.ownedBy = ownedBy
        self.contextLength = contextLength
        self.inputModalities = inputModalities
        self.supportsChat = supportsChat
        self.generatesImages = generatesImages
        self.editsImages = editsImages
    }

    public var displayName: String { ModelNameFormatter.shortName(id) }

    public var supportsVision: Bool? {
        inputModalities.map { $0.contains("image") || $0.contains("vision") }
    }

    /// Whether the model answers through the Images API: it makes images and can't chat. Nil when
    /// the server doesn't say.
    public var usesImagesAPI: Bool? {
        guard generatesImages != nil || supportsChat != nil else { return nil }
        return generatesImages == true && supportsChat != true
    }
}

/// What the server reported: whether it answered, and its models.
public struct ServerCapabilities: Codable, Sendable, Hashable {
    public var reachable: Bool
    public var models: [RemoteModel]

    public init(reachable: Bool = false, models: [RemoteModel] = []) {
        self.reachable = reachable
        self.models = models
    }

    public func model(id: String?) -> RemoteModel? {
        guard let id else { return nil }
        return models.first { $0.id == id }
    }

    public func contextLength(for modelID: String?) -> Int? {
        model(id: modelID)?.contextLength
    }
}

/// Connection status shown as the dot in the title bar.
public enum ServerStatus: Sendable, Hashable {
    case unknown
    case offline(String)
    case online

    public var label: String {
        switch self {
        case .unknown: "Checking…"
        case .offline: "Offline"
        case .online: "Online"
        }
    }

    public var isOnline: Bool { self == .online }
}

/// When Local Model Chat may choose a model without asking.
public enum AutomaticModelChoice {
    /// A model only when the choice is unambiguous: the preferred one if the server lists it, or
    /// the server's only model. Never a model picked by its position in the list.
    public static func choose(from models: [RemoteModel], preferred: String? = nil) -> String? {
        if let preferred, models.contains(where: { $0.id == preferred }) { return preferred }
        if models.count == 1 { return models[0].id }
        return nil
    }
}
