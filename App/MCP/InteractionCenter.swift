import GueeeCore
import GueeeMCP
import Observation
import SwiftUI
import UIKit

/// Requests from MCP servers that need the user: elicitation forms, links to open, and approval
/// for sampling. The root view shows them one at a time as sheets or alerts.
@MainActor
@Observable
final class InteractionCenter {
    enum Request: Identifiable {
        case form(id: UUID, serverName: String, message: String, form: ElicitationForm)
        case link(id: UUID, serverName: String, message: String, url: URL)
        case sampling(id: UUID, serverName: String, modelName: String, preview: String, maxTokens: Int)

        var id: UUID {
            switch self {
            case .form(let id, _, _, _), .link(let id, _, _, _), .sampling(let id, _, _, _, _): id
            }
        }
    }

    private(set) var current: Request?
    @ObservationIgnored private var queue: [(Request, CheckedContinuation<MCPElicitationResponse, Never>)] = []
    @ObservationIgnored private var currentContinuation: CheckedContinuation<MCPElicitationResponse, Never>?

    func elicit(serverName: String, message: String, schema: JSONValue) async -> MCPElicitationResponse {
        await enqueue(.form(id: UUID(), serverName: serverName, message: message, form: ElicitationForm(schema: schema)))
    }

    func openLink(serverName: String, message: String, url: URL) async -> MCPElicitationResponse {
        await enqueue(.link(id: UUID(), serverName: serverName, message: message, url: url))
    }

    /// `true` if the user allows the server to use the model.
    func approveSampling(serverName: String, modelName: String, preview: String, maxTokens: Int) async -> Bool {
        if case .accept = await enqueue(.sampling(id: UUID(), serverName: serverName, modelName: modelName, preview: preview, maxTokens: maxTokens)) {
            return true
        }
        return false
    }

    private func enqueue(_ request: Request) async -> MCPElicitationResponse {
        await withCheckedContinuation { continuation in
            queue.append((request, continuation))
            showNext()
            Haptics.warning()
        }
    }

    private func showNext() {
        guard current == nil, !queue.isEmpty else { return }
        let (request, continuation) = queue.removeFirst()
        current = request
        currentContinuation = continuation
    }

    func finish(_ response: MCPElicitationResponse) {
        guard current != nil else { return }
        current = nil
        let continuation = currentContinuation
        currentContinuation = nil
        continuation?.resume(returning: response)
        // Let the sheet dismiss before the next one appears.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            self.showNext()
        }
    }
}

/// Answers server-initiated MCP requests through the app's UI.
final class MCPDelegateBridge: MCPClientDelegate, @unchecked Sendable {
    @MainActor weak var app: AppModel?

    func elicit(serverName: String, message: String, schema: JSONValue) async -> MCPElicitationResponse {
        guard let center = await MainActor.run(body: { app?.interactions }) else { return .cancel }
        return await center.elicit(serverName: serverName, message: message, schema: schema)
    }

    func elicitURL(serverName: String, message: String, url: URL) async -> MCPElicitationResponse {
        guard let center = await MainActor.run(body: { app?.interactions }) else { return .cancel }
        let response = await center.openLink(serverName: serverName, message: message, url: url)
        if case .accept = response {
            await MainActor.run { UIApplication.shared.open(url) }
        }
        return response
    }

    func sample(serverName: String, request: MCPSamplingRequest) async throws -> String {
        let target = await MainActor.run { () -> (InteractionCenter, WorkspaceModel)? in
            guard let app, let workspace = app.activeWorkspaceModel else { return nil }
            return (app.interactions, workspace)
        }
        guard let target else { throw ToolError.unavailable("No model is open to run the request.") }
        let (center, workspace) = target
        let modelName = await MainActor.run { workspace.workspace.displayName }
        let preview = String((request.messages.last?.text ?? "").prefix(400))
        let approved = await center.approveSampling(serverName: serverName, modelName: modelName, preview: preview, maxTokens: request.maxTokens)
        guard approved else { throw ToolError.unavailable("The user declined the sampling request.") }
        return try await workspace.sample(request)
    }

    func roots() async -> [URL] { [] }
}

// MARK: - Form model (from goooeee, unchanged)

/// One field of an elicitation form, read from a `properties` entry of the schema.
struct ElicitationField: Identifiable {
    enum Kind {
        case text(format: String?, minLength: Int?, maxLength: Int?)
        case number(minimum: Double?, maximum: Double?, isInteger: Bool)
        case boolean
        case choice([Option])
        case multiChoice([Option], minItems: Int?, maxItems: Int?)
    }

    struct Option: Hashable {
        var value: String
        var title: String
    }

    var id: String
    var title: String
    var description: String?
    var isRequired: Bool
    var kind: Kind
}

/// Field values and validation for one elicitation request.
@MainActor
@Observable
final class ElicitationForm {
    let fields: [ElicitationField]
    var text: [String: String] = [:]
    var flags: [String: Bool] = [:]
    var selections: [String: Set<String>] = [:]
    var dates: [String: Date] = [:]
    private(set) var errors: [String: String] = [:]

    init(schema: JSONValue) {
        let properties = schema["properties"]?.objectValue ?? [:]
        let required = schema["required"]?.arrayValue?.compactMap(\.stringValue) ?? []
        // Required fields first, in the schema's order, then the rest alphabetically.
        let names = required.filter { properties[$0] != nil } + properties.keys.filter { !required.contains($0) }.sorted()
        fields = names.compactMap { name in
            guard let property = properties[name] else { return nil }
            return Self.field(name: name, property: property, required: required.contains(name))
        }
        for field in fields {
            applyDefault(properties[field.id]?["default"], to: field)
        }
    }

    private static func field(name: String, property: JSONValue, required: Bool) -> ElicitationField {
        let title = property["title"]?.stringValue ?? name
        let description = property["description"]?.stringValue
        let type = property["type"]?.stringValue ?? "string"
        let kind: ElicitationField.Kind
        if let options = options(in: property) {
            kind = .choice(options)
        } else if type == "array", let items = property["items"], let options = options(in: items) {
            kind = .multiChoice(options, minItems: property["minItems"]?.intValue, maxItems: property["maxItems"]?.intValue)
        } else {
            switch type {
            case "boolean":
                kind = .boolean
            case "number", "integer":
                kind = .number(minimum: property["minimum"]?.doubleValue, maximum: property["maximum"]?.doubleValue, isInteger: type == "integer")
            default:
                kind = .text(format: property["format"]?.stringValue, minLength: property["minLength"]?.intValue, maxLength: property["maxLength"]?.intValue)
            }
        }
        return ElicitationField(id: name, title: title, description: description, isRequired: required, kind: kind)
    }

    /// `enum` (+ optional `enumNames`), or `oneOf`/`anyOf` with `const` and `title`.
    private static func options(in property: JSONValue) -> [ElicitationField.Option]? {
        if let values = property["enum"]?.arrayValue?.compactMap(\.stringValue), !values.isEmpty {
            let names = property["enumNames"]?.arrayValue?.compactMap(\.stringValue) ?? []
            return values.enumerated().map { index, value in
                ElicitationField.Option(value: value, title: index < names.count ? names[index] : value)
            }
        }
        if let list = (property["oneOf"] ?? property["anyOf"])?.arrayValue {
            let options = list.compactMap { entry -> ElicitationField.Option? in
                guard let value = entry["const"]?.stringValue else { return nil }
                return ElicitationField.Option(value: value, title: entry["title"]?.stringValue ?? value)
            }
            return options.isEmpty ? nil : options
        }
        return nil
    }

    private func applyDefault(_ value: JSONValue?, to field: ElicitationField) {
        switch field.kind {
        case .boolean:
            flags[field.id] = value?.boolValue ?? false
        case .multiChoice:
            selections[field.id] = Set(value?.arrayValue?.compactMap(\.stringValue) ?? [])
        case .number:
            if let number = value?.doubleValue { text[field.id] = Self.format(number) }
        case .choice:
            if let string = value?.stringValue { text[field.id] = string }
        case .text(let format, _, _):
            let isDate = format == "date" || format == "date-time"
            if let string = value?.stringValue {
                text[field.id] = string
                if isDate, let date = Self.parseDate(string) { dates[field.id] = date }
            }
            // The picker always shows a date, so a required one starts at today.
            if isDate, field.isRequired, dates[field.id] == nil { dates[field.id] = Date() }
        }
    }

    // MARK: Validation

    /// Validates every field; on success returns the content to send back.
    func validatedContent() -> [String: JSONValue]? {
        var content: [String: JSONValue] = [:]
        var problems: [String: String] = [:]
        for field in fields {
            switch validate(field) {
            case .success(let value?):
                content[field.id] = value
            case .success(nil):
                break
            case .failure(let problem):
                problems[field.id] = problem.message
            }
        }
        errors = problems
        return problems.isEmpty ? content : nil
    }

    private struct Problem: Error {
        var message: String
    }

    private func validate(_ field: ElicitationField) -> Result<JSONValue?, Problem> {
        switch field.kind {
        case .boolean:
            return .success(.bool(flags[field.id] ?? false))
        case .multiChoice(_, let minItems, let maxItems):
            let chosen = selections[field.id] ?? []
            if field.isRequired && chosen.isEmpty { return .failure(Problem(message: "Choose at least one.")) }
            if let minItems, !chosen.isEmpty, chosen.count < minItems { return .failure(Problem(message: "Choose at least \(minItems).")) }
            if let maxItems, chosen.count > maxItems { return .failure(Problem(message: "Choose at most \(maxItems).")) }
            return .success(chosen.isEmpty ? nil : .array(chosen.sorted().map(JSONValue.string)))
        case .choice:
            let value = text[field.id] ?? ""
            if value.isEmpty { return field.isRequired ? .failure(Problem(message: "Choose an option.")) : .success(nil) }
            return .success(.string(value))
        case .number(let minimum, let maximum, let isInteger):
            let raw = (text[field.id] ?? "").trimmingCharacters(in: .whitespaces)
            if raw.isEmpty { return field.isRequired ? .failure(Problem(message: "Required.")) : .success(nil) }
            guard let number = Double(raw.replacingOccurrences(of: ",", with: ".")) else { return .failure(Problem(message: "Enter a number.")) }
            if isInteger && number.rounded() != number { return .failure(Problem(message: "Enter a whole number.")) }
            if let minimum, number < minimum { return .failure(Problem(message: "Must be at least \(Self.format(minimum)).")) }
            if let maximum, number > maximum { return .failure(Problem(message: "Must be at most \(Self.format(maximum)).")) }
            return .success(isInteger ? .int(Int(number)) : .double(number))
        case .text(let format, let minLength, let maxLength):
            if format == "date" || format == "date-time" {
                guard let date = dates[field.id] else { return field.isRequired ? .failure(Problem(message: "Choose a date.")) : .success(nil) }
                return .success(.string(Self.formatDate(date, withTime: format == "date-time")))
            }
            let value = text[field.id] ?? ""
            if value.isEmpty { return field.isRequired ? .failure(Problem(message: "Required.")) : .success(nil) }
            if let minLength, value.count < minLength { return .failure(Problem(message: "At least \(minLength) characters.")) }
            if let maxLength, value.count > maxLength { return .failure(Problem(message: "At most \(maxLength) characters.")) }
            if format == "email", !Self.looksLikeEmail(value) { return .failure(Problem(message: "Enter an email address.")) }
            if format == "uri" || format == "url", URL(string: value)?.scheme == nil { return .failure(Problem(message: "Enter a full URL, like https://example.com.")) }
            return .success(.string(value))
        }
    }

    private static func looksLikeEmail(_ value: String) -> Bool {
        value.range(of: #"^[^@\s]+@[^@\s]+\.[^@\s]+$"#, options: .regularExpression) != nil
    }

    static func format(_ number: Double) -> String {
        number.rounded() == number && abs(number) < 1e15 ? String(Int(number)) : String(number)
    }

    private static func parseDate(_ string: String) -> Date? {
        if let date = try? Date(string, strategy: .iso8601) { return date }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.date(from: string)
    }

    private static func formatDate(_ date: Date, withTime: Bool) -> String {
        if withTime { return date.formatted(.iso8601) }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    func error(for field: ElicitationField) -> String? {
        errors[field.id]
    }
}
