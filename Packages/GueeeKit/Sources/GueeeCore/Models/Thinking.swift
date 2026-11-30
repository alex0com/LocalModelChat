import Foundation

/// The standard thinking levels, for models without an analyzed chat template: sent as OpenAI's
/// `reasoning_effort`, or as Anthropic's thinking budget.
public enum ThinkingLevel: String, Codable, Sendable, CaseIterable, Identifiable, Hashable {
    case off
    case low
    case medium
    case high

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .off: "Off"
        case .low: "Low"
        case .medium: "Medium"
        case .high: "High"
        }
    }

    /// Value for `reasoning_effort`.
    public var reasoningEffort: String {
        switch self {
        case .off: "none"
        case .low: "low"
        case .medium: "medium"
        case .high: "high"
        }
    }

    /// Budget for Anthropic's `thinking.budget_tokens` (minimum 1024); `nil` turns thinking off.
    public var anthropicBudgetTokens: Int? {
        switch self {
        case .off: nil
        case .low: 2048
        case .medium: 8192
        case .high: 16384
        }
    }
}

/// The Thinking menu for one model: its chat template's options, or the standard levels.
///
/// A choice is stored as a string: a template option's label ("On", "4096 tokens") or a
/// standard level's raw value ("low"). A choice the model doesn't offer is ignored.
public struct ThinkingMenu: Sendable, Hashable {
    public struct Item: Sendable, Hashable, Identifiable {
        /// What's stored as the choice.
        public var id: String
        public var label: String
    }

    public var items: [Item]
    /// What the model does when nothing is sent, e.g. "On"; `nil` when unknown.
    public var defaultLabel: String?
    public var template: TemplateThinking?

    public init(template: TemplateThinking?) {
        self.template = template
        if let template {
            items = template.options.map { Item(id: $0.label, label: $0.label) }
            defaultLabel = template.defaultLabel
        } else {
            items = ThinkingLevel.allCases.map { Item(id: $0.rawValue, label: $0.label) }
            defaultLabel = nil
        }
    }

    /// Whether the model offers `choice`.
    public func contains(_ choice: String?) -> Bool {
        guard let choice else { return false }
        return items.contains { $0.id == choice }
    }

    public func label(for choice: String?) -> String? {
        items.first { $0.id == choice }?.label
    }

    /// The template has no switch (or the model always thinks), so there's nothing to choose.
    public var isEmpty: Bool { items.isEmpty }
}
