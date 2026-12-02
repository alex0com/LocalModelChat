import Foundation

/// Where an effective value came from. Shown as a badge in settings.
public enum SettingSource: String, Codable, Sendable, Hashable, Comparable {
    case chat
    case workspace
    case connection

    public var label: String {
        switch self {
        case .chat: "this chat"
        case .workspace: "this model"
        case .connection: "server"
        }
    }

    private var rank: Int {
        switch self {
        case .chat: 0
        case .workspace: 1
        case .connection: 2
        }
    }

    public static func < (lhs: SettingSource, rhs: SettingSource) -> Bool { lhs.rank < rhs.rank }
}

public struct ResolvedValue: Sendable, Hashable {
    public var value: SamplingValue
    public var source: SettingSource

    public init(value: SamplingValue, source: SettingSource) {
        self.value = value
        self.source = source
    }
}

/// Everything needed to build a request, with the source of each value.
public struct EffectiveSettings: Sendable, Hashable {
    /// Values set at some level. Anything missing isn't sent, and the server decides.
    public var sampling: [SamplingKey: ResolvedValue]
    /// The Thinking choice (see `ThinkingMenu`); `nil` sends nothing.
    public var thinking: String?
    public var thinkingSource: SettingSource?
    /// The model's analyzed chat template; `nil` = the standard levels.
    public var thinkingTemplate: TemplateThinking?
    public var systemPrompt: String?
    public var systemPromptSource: SettingSource?
    public var extraBody: JSONValue?
    /// Image model options: chat → model → defaults.
    public var image: ImageOptions = .defaults

    public init(
        sampling: [SamplingKey: ResolvedValue] = [:],
        thinking: String? = nil,
        thinkingSource: SettingSource? = nil,
        thinkingTemplate: TemplateThinking? = nil,
        systemPrompt: String? = nil,
        systemPromptSource: SettingSource? = nil,
        extraBody: JSONValue? = nil
    ) {
        self.sampling = sampling
        self.thinking = thinking
        self.thinkingSource = thinkingSource
        self.thinkingTemplate = thinkingTemplate
        self.systemPrompt = systemPrompt
        self.systemPromptSource = systemPromptSource
        self.extraBody = extraBody
    }

    /// Values that go into the request.
    public var sentSampling: SamplingSettings {
        SamplingSettings(sampling.mapValues(\.value))
    }

    public subscript(key: SamplingKey) -> ResolvedValue? { sampling[key] }

    public var thinkingMenu: ThinkingMenu { ThinkingMenu(template: thinkingTemplate) }

    /// The reply starts inside the template's reasoning tag with the current choice.
    public var reasoningStartsOpen: Bool { thinkingTemplate?.startsOpen(choice: thinking) ?? false }
}

public enum SettingsError: Error, LocalizedError, Equatable {
    case invalidExtraJSON(SettingSource, String)

    public var errorDescription: String? {
        switch self {
        case .invalidExtraJSON(let source, let message): "Extra JSON (\(source.label)) is not valid JSON: \(message)"
        }
    }
}

/// Merges server, model and chat settings: the most specific level that sets a value wins.
public struct SettingsResolver: Sendable {
    public var connection: ServerConnection
    public var workspace: SettingsOverrides
    public var chat: SettingsOverrides
    public var thinkingTemplate: TemplateThinking?

    public init(
        connection: ServerConnection,
        workspace: SettingsOverrides = SettingsOverrides(),
        chat: SettingsOverrides = SettingsOverrides(),
        thinkingTemplate: TemplateThinking? = nil
    ) {
        self.connection = connection
        self.workspace = workspace
        self.chat = chat
        self.thinkingTemplate = thinkingTemplate
    }

    public func resolve() throws -> EffectiveSettings {
        var result = EffectiveSettings(thinkingTemplate: thinkingTemplate)

        // Thinking: chat → model. Choices the model's menu doesn't have are ignored.
        let menu = ThinkingMenu(template: thinkingTemplate)
        for (source, choice) in [(SettingSource.chat, chat.thinking), (.workspace, workspace.thinking)] where menu.contains(choice) {
            result.thinking = choice
            result.thinkingSource = source
            break
        }

        // Sampling: chat → model → server.
        let layers: [(SettingSource, SamplingSettings)] = [
            (.chat, chat.sampling),
            (.workspace, workspace.sampling),
            (.connection, connection.sampling),
        ]
        for key in SamplingKey.allCases {
            for (source, layer) in layers {
                if let value = layer[key] {
                    result.sampling[key] = ResolvedValue(value: value, source: source)
                    break
                }
            }
        }

        // System prompt: chat → model → server. An empty string at a level clears it.
        for (source, prompt) in [(SettingSource.chat, chat.systemPrompt), (.workspace, workspace.systemPrompt), (.connection, connection.systemPrompt)] {
            if let prompt {
                let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
                result.systemPrompt = trimmed.isEmpty ? nil : prompt
                result.systemPromptSource = source
                break
            }
        }

        // Extra JSON: server, then model, then chat merged on top.
        var extra: JSONValue?
        for (source, json) in [(SettingSource.connection, connection.extraBodyJSON), (.workspace, workspace.extraBodyJSON), (.chat, chat.extraBodyJSON)] {
            guard let json, !json.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            do {
                let parsed = try JSONValue.parse(json)
                extra = extra.map { $0.merging(parsed) } ?? parsed
            } catch {
                throw SettingsError.invalidExtraJSON(source, String(describing: error))
            }
        }
        result.extraBody = extra

        // Image options: chat → model → defaults, field by field.
        result.image = (chat.image ?? ImageOptions()).merged(over: (workspace.image ?? ImageOptions()).merged(over: .defaults))
        return result
    }
}

extension EffectiveSettings {
    /// What a request carries for thinking and sampling, as `name value` lines. Shown in settings.
    public func sentFields(apiStyle: APIStyle) -> (thinking: [String], sampling: [String]) {
        var thinkingFields: [String] = []
        switch apiStyle {
        case .openAIChat:
            let fields = ThinkingRequest.openAI(choice: thinking, template: thinkingTemplate)
            for (key, value) in fields.body.sorted(by: { $0.key < $1.key }) {
                if case .object(let nested) = value {
                    for (inner, innerValue) in nested.sorted(by: { $0.key < $1.key }) {
                        thinkingFields.append("\(key).\(inner) \(innerValue.encodedString())")
                    }
                } else {
                    thinkingFields.append("\(key) \(value.encodedString())")
                }
            }
            if let suffix = fields.systemPromptSuffix { thinkingFields.append("system prompt + \(suffix)") }
        case .anthropicMessages:
            if let budget = ThinkingRequest.anthropicBudget(choice: thinking) {
                thinkingFields.append("thinking.budget_tokens \(budget)")
            }
        case .onDevice:
            let context = ThinkingRequest.templateContext(choice: thinking, template: thinkingTemplate)
            for (key, value) in context.variables.sorted(by: { $0.key < $1.key }) {
                thinkingFields.append("template \(key) \(value.encodedString())")
            }
            if let suffix = context.systemPromptSuffix { thinkingFields.append("system prompt + \(suffix)") }
        }
        let sent = sentSampling
        let samplingFields = SamplingKey.displayOrder.compactMap { key -> String? in
            sent[key].map { "\(key.rawValue) \($0.displayString)" }
        }
        return (thinkingFields, samplingFields)
    }
}
