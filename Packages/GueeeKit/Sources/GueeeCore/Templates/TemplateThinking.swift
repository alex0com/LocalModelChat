import Foundation
import Jinja

/// How a model's chat template switches thinking, worked out from the template by
/// `ThinkingTemplateAnalyzer` and editable afterwards.
public struct TemplateThinking: Codable, Sendable, Hashable {
    public enum Mechanism: Codable, Sendable, Hashable {
        /// A template variable, sent in `chat_template_kwargs` (e.g. `enable_thinking`).
        case variable(String)
        /// Text the template looks for in the system prompt, e.g. `/think` and `/no_think`.
        case promptSwitch
        /// The template has no switch: the model always thinks the same way.
        case none
    }

    public struct Option: Codable, Sendable, Hashable, Identifiable {
        public var label: String
        /// The variable's value, or the text appended to the system prompt for `.promptSwitch`.
        public var value: JSONValue
        /// With this option the generation prompt opens the reasoning tag, so the reply starts
        /// inside it and only the closing tag appears.
        public var startsOpen: Bool

        public var id: String { label }

        public init(label: String, value: JSONValue, startsOpen: Bool = false) {
            self.label = label
            self.value = value
            self.startsOpen = startsOpen
        }
    }

    public var mechanism: Mechanism
    public var options: [Option]
    /// The option the template uses when nothing is sent.
    public var defaultLabel: String?
    /// Also send the value as a top-level field of the same name, for servers that hand it to
    /// the template themselves (`reasoning_effort`).
    public var sendTopLevel: Bool
    /// Without a choice, the reply starts inside the reasoning tag.
    public var startsOpen: Bool
    /// Reasoning tags the template uses, e.g. `<think>` and `</think>`.
    public var openTag: String?
    public var closeTag: String?
    /// Where the template came from: a URL, or "Pasted".
    public var source: String?
    /// What the analysis couldn't tell, shown with the result.
    public var notes: [String]

    public init(
        mechanism: Mechanism,
        options: [Option] = [],
        defaultLabel: String? = nil,
        sendTopLevel: Bool = false,
        startsOpen: Bool = false,
        openTag: String? = nil,
        closeTag: String? = nil,
        source: String? = nil,
        notes: [String] = []
    ) {
        self.mechanism = mechanism
        self.options = options
        self.defaultLabel = defaultLabel
        self.sendTopLevel = sendTopLevel
        self.startsOpen = startsOpen
        self.openTag = openTag
        self.closeTag = closeTag
        self.source = source
        self.notes = notes
    }

    public func option(_ label: String?) -> Option? {
        guard let label else { return nil }
        return options.first { $0.label == label }
    }

    /// Whether the reply starts inside the reasoning tag with this choice (`nil` = default).
    public func startsOpen(choice: String?) -> Bool {
        option(choice)?.startsOpen ?? startsOpen
    }

    /// One line for lists: "enable_thinking: Off, On".
    public var summary: String {
        switch mechanism {
        case .variable(let name): "\(name): " + options.map(\.label).joined(separator: ", ")
        case .promptSwitch: "System prompt: " + options.map { "\($0.label) (\($0.value.stringValue ?? ""))" }.joined(separator: ", ")
        case .none: startsOpen || openTag != nil ? "Always thinks" : "No thinking switch"
        }
    }
}

public enum TemplateAnalysisError: Error, LocalizedError, Equatable {
    case parse(String)
    case render(String)

    public var errorDescription: String? {
        switch self {
        case .parse(let message): "The template couldn't be read: \(message)"
        case .render(let message): "The template couldn't be rendered: \(message)"
        }
    }
}

/// Finds how a chat template switches thinking by rendering it with candidate values and
/// keeping the values that change the prompt.
public enum ThinkingTemplateAnalyzer {
    public static func analyze(_ source: String, origin: String? = nil) throws -> TemplateThinking {
        let template: Template
        do {
            // Hugging Face renders chat templates with trim_blocks and lstrip_blocks.
            template = try Template(source, with: .init(lstripBlocks: true, trimBlocks: true))
        } catch {
            throw TemplateAnalysisError.parse(String(describing: error))
        }
        let renderer = Renderer(template: template)
        let baseline: String
        do {
            baseline = try renderer.render([:])
        } catch {
            throw TemplateAnalysisError.render(String(describing: error))
        }
        let code = Code(source)
        let tags = reasoningTags(in: source)

        var result = bestVariable(code: code, renderer: renderer, baseline: baseline)
            ?? promptSwitch(code: code, renderer: renderer, baseline: baseline)
            ?? TemplateThinking(mechanism: .none)

        // Without a choice the template does what its default option does.
        result.startsOpen = result.option(result.defaultLabel)?.startsOpen
            ?? (renderer.opensTag(renderer.generationPrompt([:])) != nil)
        let opened = result.options.contains(where: \.startsOpen) || result.startsOpen
        let openTag = opened ? (renderer.opensTag(renderer.generationPrompt([:])) ?? tags?.open) : tags?.open
        result.openTag = openTag
        result.closeTag = openTag.flatMap { open in knownTags.first { $0.0 == open }?.1 } ?? tags?.close
        if source.contains("<|channel|>") {
            result.notes.append("Uses gpt-oss channels; the reasoning is shown separately.")
        }
        result.source = origin
        if result.mechanism == .none {
            result.notes.append(result.startsOpen || tags != nil
                ? "The template has no thinking switch; the model always thinks."
                : "The template has no thinking switch.")
        }
        return result
    }

    // MARK: Template variables

    /// The candidate variable whose values change the prompt the most.
    static func bestVariable(code: Code, renderer: Renderer, baseline: String) -> TemplateThinking? {
        var found: [TemplateThinking] = []
        for name in code.candidateVariables() {
            if let result = analyzeVariable(name, code: code, renderer: renderer, baseline: baseline) {
                found.append(result)
            }
        }
        // Levels (strings or budgets) say more than an on/off switch.
        return found.max { $0.options.count < $1.options.count }
    }

    static func analyzeVariable(_ name: String, code: Code, renderer: Renderer, baseline: String) -> TemplateThinking? {
        func render(_ value: JSONValue) -> String? {
            try? renderer.render([name: value])
        }

        // Text values the template compares the variable with.
        let literals = code.stringLiterals(comparedWith: name)
        var options: [(JSONValue, String)] = literals.compactMap { literal in
            render(.string(literal)).map { (.string(literal), $0) }
        }
        var notes: [String] = []
        if Set(options.map(\.1)).count < 2 {
            // A value written into the prompt as is (gpt-oss: "Reasoning: {{ reasoning_effort }}").
            if let a = render(.string("gueee-probe-a")), let b = render(.string("gueee-probe-b")),
               a != b, a.contains("gueee-probe-a") {
                options = ["low", "medium", "high"].compactMap { level in render(.string(level)).map { (.string(level), $0) } }
                notes.append("The template accepts any value for \(name); low, medium and high are common ones. Edit them if the model card lists others.")
            } else {
                options = []
            }
        }
        if options.isEmpty {
            // Token budgets (Seed-OSS: thinking_budget).
            let numbers = code.numbers(comparedWith: name)
            let rendered = numbers.compactMap { number in render(.int(number)).map { (JSONValue.int(number), $0) } }
            if Set(rendered.map(\.1)).count >= 2 { options = rendered }
        }
        if options.isEmpty, let on = render(.bool(true)), let off = render(.bool(false)), on != off {
            options = [(.bool(false), off), (.bool(true), on)]
        }
        guard Set(options.map(\.1)).count >= 2 || options.contains(where: { $0.1 != baseline }) else { return nil }

        // One option per distinct prompt, labelled for the menu.
        var seen = Set<String>()
        var built: [TemplateThinking.Option] = []
        var defaultLabel: String?
        for (value, prompt) in options where seen.insert(prompt).inserted {
            let label = label(for: value)
            let generation = renderer.generationPrompt([name: value])
            built.append(TemplateThinking.Option(label: label, value: value, startsOpen: renderer.opensTag(generation) != nil))
            if prompt == baseline { defaultLabel = label }
        }
        return TemplateThinking(
            mechanism: .variable(name),
            options: built,
            defaultLabel: defaultLabel,
            sendTopLevel: name == "reasoning_effort",
            notes: notes
        )
    }

    /// A menu label for a value: "On", "Off", "4096 tokens", "High".
    public static func label(for value: JSONValue) -> String {
        switch value {
        case .bool(let on): on ? "On" : "Off"
        case .int(let tokens):
            switch tokens {
            case ..<0: "Unlimited"
            case 0: "Off"
            default: "\(tokens) tokens"
            }
        case .string(let text): text.prefix(1).uppercased() + text.dropFirst()
        default: value.encodedString()
        }
    }

    // MARK: System prompt switches

    /// `/think` and `/no_think` in the system prompt (Nemotron, SmolLM3).
    static func promptSwitch(code: Code, renderer: Renderer, baseline: String) -> TemplateThinking? {
        let switches = code.switchLiterals()
        guard switches.count >= 2 else { return nil }
        var built: [TemplateThinking.Option] = []
        var defaultLabel: String?
        var prompts = Set<String>()
        let baselinePrompt = renderer.generationPrompt([:])
        for literal in switches {
            guard (try? renderer.render([:], system: literal)) != nil else { continue }
            let generation = renderer.generationPrompt([:], system: literal)
            guard prompts.insert(generation).inserted else { continue }
            let label = literal.contains("no") ? "Off" : "On"
            built.append(TemplateThinking.Option(label: label, value: .string(literal), startsOpen: renderer.opensTag(generation) != nil))
            if generation == baselinePrompt { defaultLabel = label }
        }
        guard built.count >= 2 else { return nil }
        return TemplateThinking(mechanism: .promptSwitch, options: built.sorted { $0.label == "Off" && $1.label != "Off" }, defaultLabel: defaultLabel)
    }

    // MARK: Reasoning tags

    static let knownTags: [(String, String)] = [
        ("<think>", "</think>"),
        ("<seed:think>", "</seed:think>"),
        ("<thinking>", "</thinking>"),
        ("[THINK]", "[/THINK]"),
    ]

    static func reasoningTags(in source: String) -> (open: String, close: String)? {
        knownTags.first { source.contains($0.0) && source.contains($0.1) }.map { (open: $0.0, close: $0.1) }
    }
}

// MARK: - Rendering

extension ThinkingTemplateAnalyzer {
    struct Renderer {
        let template: Template

        static let user = "Hello"

        /// The whole prompt for a short conversation, with `variables` set.
        func render(_ variables: [String: JSONValue], system: String? = nil, generationPrompt: Bool = true) throws -> String {
            var messages: [Value] = []
            if let system {
                messages.append(Self.message("system", "You are a helpful assistant. " + system))
            }
            messages.append(Self.message("user", Self.user))
            var context: [String: Value] = [
                "messages": .array(messages),
                "add_generation_prompt": .boolean(generationPrompt),
                "bos_token": .string(""),
                "eos_token": .string(""),
            ]
            for (name, value) in variables {
                context[name] = Self.value(value)
            }
            return try template.render(context)
        }

        /// What the template adds after the last message to start the reply.
        func generationPrompt(_ variables: [String: JSONValue], system: String? = nil) -> String {
            guard let full = try? render(variables, system: system, generationPrompt: true) else { return "" }
            guard let prefix = try? render(variables, system: system, generationPrompt: false), full.hasPrefix(prefix) else { return full }
            return String(full.dropFirst(prefix.count))
        }

        /// The reasoning tag the generation prompt leaves open, e.g. `<think>`.
        func opensTag(_ generationPrompt: String) -> String? {
            let trimmed = generationPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
            for (open, close) in ThinkingTemplateAnalyzer.knownTags where trimmed.hasSuffix(open) {
                // `<think>\n\n</think>` is a closed (empty) block, not an open one.
                if let openRange = trimmed.range(of: open, options: .backwards),
                   !trimmed[openRange.upperBound...].contains(close) {
                    return open
                }
            }
            return nil
        }

        static func value(_ json: JSONValue) -> Value {
            switch json {
            case .null: .null
            case .bool(let value): .boolean(value)
            case .int(let value): .int(value)
            case .double(let value): .double(value)
            case .string(let value): .string(value)
            case .array(let values): .array(values.map(value))
            case .object(let object):
                .object(OrderedDictionary(uniqueKeysWithValues: object.map { (ObjectKey.string($0.key), value($0.value)) }))
            }
        }

        static func message(_ role: String, _ content: String) -> Value {
            var object = OrderedDictionary<ObjectKey, Value>()
            object["role"] = .string(role)
            object["content"] = .string(content)
            return .object(object)
        }
    }
}

// MARK: - Reading the template's code

extension ThinkingTemplateAnalyzer {
    /// The template's statements and expressions, without comments and plain text.
    struct Code {
        let text: String

        init(_ source: String) {
            var source = source
            // Comments, e.g. gpt-oss documents its kwargs in one.
            while let start = source.range(of: "{#"), let end = source.range(of: "#}", range: start.upperBound..<source.endIndex) {
                source.removeSubrange(start.lowerBound..<end.upperBound)
            }
            var parts: [String] = []
            var rest = source[...]
            while let open = [rest.range(of: "{%"), rest.range(of: "{{")].compactMap({ $0 }).min(by: { $0.lowerBound < $1.lowerBound }) {
                let opener = rest[open]
                let closer = opener == "{%" ? "%}" : "}}"
                guard let close = rest.range(of: closer, range: open.upperBound..<rest.endIndex) else { break }
                parts.append(String(rest[open.upperBound..<close.lowerBound]))
                rest = rest[close.upperBound...]
            }
            text = parts.joined(separator: "\n")
        }

        /// The code with string literals blanked out.
        var withoutStrings: String {
            text.replacingOccurrences(of: #"'[^']*'|"[^"]*""#, with: "''", options: .regularExpression)
        }

        /// Variables that look like thinking controls and come from outside the template: they're
        /// checked with `is defined`, or used without being set.
        func candidateVariables() -> [String] {
            let code = withoutStrings
            let pattern = #"(?<![\.\w\[])([A-Za-z_]\w*)"#
            let names = matches(pattern, in: code).filter { name in
                let lower = name.lowercased()
                return ["think", "reason", "effort", "budget"].contains { lower.contains($0) }
                    && !["reasoning_content", "thinking_content"].contains(lower)
            }
            var seen = Set<String>()
            return names.filter { name in
                guard seen.insert(name).inserted else { return false }
                let checked = code.range(of: #"\b\#(name)\s+is\s+(not\s+)?defined"#, options: .regularExpression) != nil
                let set = code.range(of: #"\bset\s+\#(name)\s*="#, options: .regularExpression) != nil
                return checked || !set
            }
        }

        /// String literals compared with `name` (`name == 'x'`, `'x' == name`, `name in ['x', 'y']`),
        /// in the order they appear.
        func stringLiterals(comparedWith name: String) -> [String] {
            var literals: [(Int, String)] = []
            for pattern in [
                #"\b\#(name)\s*[!=]=\s*['"]([^'"]*)['"]"#,
                #"['"]([^'"]*)['"]\s*[!=]=\s*\#(name)\b"#,
            ] {
                literals += positionedMatches(pattern, in: text)
            }
            for (offset, list) in positionedMatches(#"\b\#(name)\s+(?:not\s+)?in\s*[\[\(]([^\]\)]*)[\]\)]"#, in: text) {
                literals += positionedMatches(#"['"]([^'"]*)['"]"#, in: list).map { (offset + $0.0, $0.1) }
            }
            var seen = Set<String>()
            return literals.sorted { $0.0 < $1.0 }.map(\.1).filter { !$0.isEmpty && seen.insert($0).inserted }
        }

        /// Numbers compared with `name`, and the keys of number-keyed tables (Seed-OSS budgets).
        func numbers(comparedWith name: String) -> [Int] {
            var numbers = matches(#"\b\#(name)\s*(?:[<>]=?|[!=]=)\s*(-?\d+)"#, in: text).compactMap { Int($0) }
            numbers += matches(#"[\{,]\s*(\d+)\s*:"#, in: text).compactMap { Int($0) }
            numbers += matches(#"\bset\s+\#(name)\s*=\s*(-?\d+)"#, in: text).compactMap { Int($0) }
            return Array(Set(numbers)).sorted().prefix(8).map { $0 }
        }

        /// `/think` and `/no_think`-style literals the template looks for with `in`.
        func switchLiterals() -> [String] {
            let found = matches(#"['"](/[a-z_]*think)['"]\s+in\b"#, in: text)
            var seen = Set<String>()
            return found.filter { seen.insert($0).inserted }
        }

        /// First capture group of each match, with its offset in `text`.
        private func positionedMatches(_ pattern: String, in text: String) -> [(Int, String)] {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
            let range = NSRange(text.startIndex..., in: text)
            return regex.matches(in: text, range: range).compactMap { match in
                let group = match.numberOfRanges > 1 ? match.range(at: 1) : match.range
                return Range(group, in: text).map { (group.location, String(text[$0])) }
            }
        }

        private func matches(_ pattern: String, in text: String) -> [String] {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
            let range = NSRange(text.startIndex..., in: text)
            return regex.matches(in: text, range: range).compactMap { match in
                let group = match.numberOfRanges > 1 ? match.range(at: 1) : match.range
                return Range(group, in: text).map { String(text[$0]) }
            }
        }
    }
}
