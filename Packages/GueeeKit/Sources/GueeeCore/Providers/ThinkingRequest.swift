import Foundation

/// Turns the Thinking choice into request fields.
///
/// With an analyzed chat template, the choice is one of the template's options and goes into
/// `chat_template_kwargs` (or the system prompt). Without one, it's a standard level sent as
/// `reasoning_effort`. No choice sends nothing, so the server and template decide.
public enum ThinkingRequest {
    public struct Fields: Sendable, Hashable {
        /// Fields merged into the request body.
        public var body: [String: JSONValue] = [:]
        /// Text appended to the system prompt (`/no_think`).
        public var systemPromptSuffix: String?
    }

    public static func openAI(choice: String?, template: TemplateThinking?) -> Fields {
        var fields = Fields()
        guard let choice else { return fields }
        if let template {
            guard let option = template.option(choice) else { return fields }
            switch template.mechanism {
            case .variable(let name):
                fields.body["chat_template_kwargs"] = [name: option.value]
                if template.sendTopLevel { fields.body[name] = option.value }
            case .promptSwitch:
                fields.systemPromptSuffix = option.value.stringValue
            case .none:
                break
            }
        } else if let level = ThinkingLevel(rawValue: choice) {
            fields.body["reasoning_effort"] = .string(level.reasoningEffort)
        }
        return fields
    }

    /// For on-device models: variables passed to the model's chat template when the prompt is
    /// rendered, and text appended to the system prompt. A standard level without an analyzed
    /// template becomes `reasoning_effort`, which templates that know it (gpt-oss) use and the
    /// rest ignore.
    public static func templateContext(choice: String?, template: TemplateThinking?) -> (variables: [String: JSONValue], systemPromptSuffix: String?) {
        let fields = openAI(choice: choice, template: template)
        var variables = fields.body["chat_template_kwargs"]?.objectValue ?? [:]
        for (key, value) in fields.body where key != "chat_template_kwargs" {
            variables[key] = value
        }
        return (variables, fields.systemPromptSuffix)
    }

    /// Anthropic's `thinking.budget_tokens` for a standard level; `nil` sends no thinking.
    public static func anthropicBudget(choice: String?) -> Int? {
        choice.flatMap(ThinkingLevel.init(rawValue:))?.anthropicBudgetTokens
    }
}
