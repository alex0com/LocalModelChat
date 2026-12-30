import Foundation

/// Which tool sources and individual tools are enabled.
public struct ToolSelection: Codable, Sendable, Hashable {
    /// Enabled MCP server IDs.
    public var mcpServerIDs: Set<UUID>
    /// Tool keys (`ToolDefinition.key`) that were switched off individually.
    public var disabledToolKeys: Set<String>

    public init(mcpServerIDs: Set<UUID> = [], disabledToolKeys: Set<String> = []) {
        self.mcpServerIDs = mcpServerIDs
        self.disabledToolKeys = disabledToolKeys
    }

    public var isEmpty: Bool { mcpServerIDs.isEmpty }
}

/// Settings that can be layered: connection → workspace (this model) → conversation.
public struct SettingsOverrides: Codable, Sendable, Hashable {
    public var sampling: SamplingSettings
    /// A Thinking menu choice (see `ThinkingMenu`); `nil` = inherit.
    public var thinking: String?
    public var systemPrompt: String?
    public var extraBodyJSON: String?
    /// Image model options (size, quality…); unset fields inherit.
    public var image: ImageOptions?

    public init(
        sampling: SamplingSettings = SamplingSettings(),
        thinking: String? = nil,
        systemPrompt: String? = nil,
        extraBodyJSON: String? = nil,
        image: ImageOptions? = nil
    ) {
        self.sampling = sampling
        self.thinking = thinking
        self.systemPrompt = systemPrompt
        self.extraBodyJSON = extraBodyJSON
        self.image = image
    }

    public var isEmpty: Bool {
        sampling.isEmpty && thinking == nil && systemPrompt == nil && extraBodyJSON == nil && (image ?? ImageOptions()) == ImageOptions()
    }
}

/// One model on one server, with its own chats, settings and tools.
///
/// There is exactly one workspace per (connection, model ID): the database enforces it, and
/// workspaces are created automatically the first time a model is opened on a server. A
/// workspace's model never changes; choosing another model opens that model's workspace.
public struct Workspace: Identifiable, Codable, Sendable, Hashable {
    public var id: UUID
    public var connectionID: UUID
    /// The model ID exactly as the server reports it.
    public var modelID: String
    /// How the model's chat template switches thinking; `nil` = the standard levels.
    public var thinkingTemplate: TemplateThinking?
    /// "This Model" settings: overrides for this model on this server.
    public var overrides: SettingsOverrides
    public var tools: ToolSelection
    /// Whether this model answers through the Images API: `true` image model, `false` chat model,
    /// `nil` decided from the server's model list and the model's name.
    public var imageModel: Bool?
    /// Shown in the Models list. Removing a model from the list hides its workspace (its chats go
    /// to Recently Deleted); recovering a chat or adding the model again shows it again.
    public var isListed: Bool
    /// The chat that was open last, restored when the workspace is opened.
    public var lastConversationID: UUID?
    public var sortIndex: Int
    public var lastOpenedAt: Date?
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        connectionID: UUID,
        modelID: String,
        thinkingTemplate: TemplateThinking? = nil,
        overrides: SettingsOverrides = SettingsOverrides(),
        tools: ToolSelection = ToolSelection(),
        imageModel: Bool? = nil,
        isListed: Bool = true,
        lastConversationID: UUID? = nil,
        sortIndex: Int = 0,
        lastOpenedAt: Date? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.connectionID = connectionID
        self.modelID = modelID
        self.thinkingTemplate = thinkingTemplate
        self.overrides = overrides
        self.tools = tools
        self.imageModel = imageModel
        self.isListed = isListed
        self.lastConversationID = lastConversationID
        self.sortIndex = sortIndex
        self.lastOpenedAt = lastOpenedAt
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    /// The name shown in lists and titles: the model's short name.
    public var displayName: String { ModelNameFormatter.shortName(modelID) }
}

public enum ModelNameFormatter {
    /// `mlx-community/Qwen3-32B-4bit` → `Qwen3-32B-4bit`; `/models/x/qwen3-32b-q4_k_m.gguf` → `qwen3-32b-q4_k_m`.
    public static func shortName(_ modelID: String) -> String {
        if modelID == LocalModelCatalog.appleModelID { return "Apple On-Device Model" }
        var name = modelID
        if let slash = name.lastIndex(of: "/") { name = String(name[name.index(after: slash)...]) }
        if name.lowercased().hasSuffix(".gguf") { name.removeLast(5) }
        return name.isEmpty ? modelID : name
    }

    /// Alphabetical, ignoring case, with numbers in numeric order ("lfm-3-1.7b" before "lfm-3-12b").
    public static func precedes(_ lhs: String, _ rhs: String) -> Bool {
        switch lhs.compare(rhs, options: [.caseInsensitive, .numeric]) {
        case .orderedAscending: true
        case .orderedDescending: false
        case .orderedSame: lhs < rhs
        }
    }

    /// Items ordered by the short model name menus show, then by the full ID.
    public static func sortedByShortName<Item>(_ items: [Item], id: (Item) -> String) -> [Item] {
        items.sorted { lhs, rhs in
            let (leftID, rightID) = (id(lhs), id(rhs))
            let (left, right) = (shortName(leftID), shortName(rightID))
            if left.compare(right, options: [.caseInsensitive, .numeric]) == .orderedSame { return precedes(leftID, rightID) }
            return precedes(left, right)
        }
    }

    public static func sortedByShortName(_ modelIDs: [String]) -> [String] {
        sortedByShortName(modelIDs) { $0 }
    }
}
