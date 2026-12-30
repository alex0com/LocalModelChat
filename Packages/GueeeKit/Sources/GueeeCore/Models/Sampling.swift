import Foundation

/// The sampling parameters Local Model Chat offers: OpenAI's standard ones plus `top_k`, `min_p` and
/// `repetition_penalty`, which most self-hosted OpenAI-compatible servers accept.
///
/// Settings are stored as a sparse map keyed by `SamplingKey`; a missing key means
/// "not sent, the server decides". The raw value is the field name in requests.
public enum SamplingKey: String, Codable, Sendable, CaseIterable, Hashable, Identifiable {
    case temperature
    case topP = "top_p"
    case topK = "top_k"
    case minP = "min_p"
    case maxTokens = "max_tokens"
    case repetitionPenalty = "repetition_penalty"
    case presencePenalty = "presence_penalty"
    case frequencyPenalty = "frequency_penalty"
    case seed
    case stop

    public var id: String { rawValue }

    /// Accepts the raw value or a common alias (llama.cpp's `repeat_penalty`).
    public init?(name: String) {
        switch name {
        case "repeat_penalty": self = .repetitionPenalty
        default: self.init(rawValue: name)
        }
    }

    public enum Kind: Sendable {
        case double(range: ClosedRange<Double>, step: Double)
        case int(range: ClosedRange<Int>)
        case strings
    }

    public var kind: Kind {
        switch self {
        case .temperature: .double(range: 0...2, step: 0.05)
        case .topK: .int(range: 0...500)
        case .topP, .minP: .double(range: 0...1, step: 0.01)
        case .maxTokens: .int(range: 1...1_048_576)
        case .repetitionPenalty: .double(range: 0...2, step: 0.01)
        case .presencePenalty, .frequencyPenalty: .double(range: -2...2, step: 0.05)
        case .seed: .int(range: 0...Int(Int32.max))
        case .stop: .strings
        }
    }

    public var label: String {
        switch self {
        case .temperature: "Temperature"
        case .topP: "Top P"
        case .topK: "Top K"
        case .minP: "Min P"
        case .maxTokens: "Max tokens"
        case .repetitionPenalty: "Repetition penalty"
        case .presencePenalty: "Presence penalty"
        case .frequencyPenalty: "Frequency penalty"
        case .seed: "Seed"
        case .stop: "Stop sequences"
        }
    }

    public var help: String {
        switch self {
        case .temperature: "Randomness of the output. Higher is more random, lower is more focused."
        case .topP: "Sample from the smallest set of tokens whose probabilities add up to P."
        case .topK: "Sample only from the K most likely tokens. 0 disables it. Not part of OpenAI's API; most self-hosted servers accept it."
        case .minP: "Drop tokens less likely than P times the most likely token. Not part of OpenAI's API; most self-hosted servers accept it."
        case .maxTokens: "Maximum number of tokens to generate."
        case .repetitionPenalty: "Penalize recently used tokens. 1.0 disables it. Not part of OpenAI's API; most self-hosted servers accept it."
        case .presencePenalty: "Penalize tokens that already appeared at all."
        case .frequencyPenalty: "Penalize tokens by how often they appeared."
        case .seed: "Random seed for reproducible output."
        case .stop: "Generation stops when one of these strings is produced."
        }
    }

    /// Shown under "Advanced Sampling".
    public var isAdvanced: Bool {
        switch self {
        case .temperature, .topP, .topK, .minP, .maxTokens: false
        default: true
        }
    }

    /// The order used in settings and in generated requests.
    public static let displayOrder: [SamplingKey] = [
        .temperature, .topP, .topK, .minP, .maxTokens, .repetitionPenalty, .presencePenalty, .frequencyPenalty,
        .seed, .stop,
    ]
}

/// A single sampling value.
public enum SamplingValue: Sendable, Hashable, Codable {
    case double(Double)
    case int(Int)
    case bool(Bool)
    case strings([String])

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Int.self) {
            self = .int(value)
        } else if let value = try? container.decode(Double.self) {
            self = .double(value)
        } else if let value = try? container.decode([String].self) {
            self = .strings(value)
        } else if let value = try? container.decode(String.self) {
            self = .strings(value.split(separator: ";").map(String.init))
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unsupported sampling value")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .double(let value): try container.encode(value)
        case .int(let value): try container.encode(value)
        case .bool(let value): try container.encode(value)
        case .strings(let value): try container.encode(value)
        }
    }

    public var jsonValue: JSONValue {
        switch self {
        case .double(let value): .double(value)
        case .int(let value): .int(value)
        case .bool(let value): .bool(value)
        case .strings(let value): .array(value.map(JSONValue.string))
        }
    }

    public var doubleValue: Double? {
        switch self {
        case .double(let value): value
        case .int(let value): Double(value)
        default: nil
        }
    }

    /// Converts a server-reported JSON value into a sampling value of the right kind for `key`.
    public init?(json: JSONValue, for key: SamplingKey) {
        switch key.kind {
        case .double:
            guard let value = json.doubleValue else { return nil }
            self = .double(value)
        case .int:
            guard let value = json.intValue else { return nil }
            self = .int(value)
        case .strings:
            if let array = json.arrayValue {
                self = .strings(array.compactMap(\.stringValue))
            } else if let string = json.stringValue {
                self = .strings(string.split(separator: ";").map(String.init))
            } else {
                return nil
            }
        }
    }

    /// Normalizes a value to the representation expected for `key` (e.g. `0.0` → `.int(0)` for top-k).
    public func normalized(for key: SamplingKey) -> SamplingValue {
        switch (key.kind, self) {
        case (.int, .double(let value)): .int(Int(value.rounded()))
        case (.double, .int(let value)): .double(Double(value))
        default: self
        }
    }

    public var displayString: String {
        switch self {
        case .double(let value):
            let formatted = String(format: "%.3f", value)
            var trimmed = formatted
            while trimmed.hasSuffix("0") { trimmed.removeLast() }
            if trimmed.hasSuffix(".") { trimmed.removeLast() }
            return trimmed
        case .int(let value): return String(value)
        case .bool(let value): return value ? "on" : "off"
        case .strings(let value): return value.joined(separator: ", ")
        }
    }
}

/// A sparse set of sampling values. Missing keys are not sent.
public struct SamplingSettings: Sendable, Hashable, Codable {
    public var values: [SamplingKey: SamplingValue]

    public init(_ values: [SamplingKey: SamplingValue] = [:]) {
        self.values = values
    }

    public subscript(key: SamplingKey) -> SamplingValue? {
        get { values[key] }
        set { values[key] = newValue?.normalized(for: key) }
    }

    public var isEmpty: Bool { values.isEmpty }

    /// Values from `other` win.
    public func overlaid(with other: SamplingSettings) -> SamplingSettings {
        SamplingSettings(values.merging(other.values) { _, new in new })
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode([String: SamplingValue].self)
        var values: [SamplingKey: SamplingValue] = [:]
        for (name, value) in raw {
            if let key = SamplingKey(name: name) { values[key] = value.normalized(for: key) }
        }
        self.values = values
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(Dictionary(uniqueKeysWithValues: values.map { ($0.key.rawValue, $0.value) }))
    }
}
