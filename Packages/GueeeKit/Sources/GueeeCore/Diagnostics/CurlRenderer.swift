import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct CurlExample: Identifiable, Sendable, Hashable {
    public var id: String
    public var title: String
    public var command: String
    public var note: String?

    public init(id: String, title: String, command: String, note: String? = nil) {
        self.id = id
        self.title = title
        self.command = command
        self.note = note
    }
}

/// Renders the app's real requests as curl commands.
public enum CurlRenderer {
    public static let keyPlaceholder = "$GUEEE_API_KEY"

    /// Renders a request. With `revealKey == false` the API key is replaced by `$GUEEE_API_KEY`.
    public static func render(_ request: URLRequest, revealKey: Bool = false) -> String {
        var lines = commandLines(request, revealKey: revealKey)
        if let body = request.httpBody, !body.isEmpty {
            let pretty = (try? JSONValue.parse(body).encodedString(pretty: true)) ?? String(decoding: body, as: UTF8.self)
            lines.append("  --data-binary @- <<'JSON'\n\(pretty)\nJSON")
        }
        return lines.joined(separator: " \\\n")
    }

    /// Renders a `multipart/form-data` request with `-F` fields; files are read from the current
    /// directory by name.
    public static func render(_ request: URLRequest, form: [FormField], revealKey: Bool = false) -> String {
        var lines = commandLines(request, revealKey: revealKey, skipping: ["content-type"])
        for field in form {
            switch field {
            case .text(let name, let value):
                lines.append("  -F " + quote("\(name)=\(value)"))
            case .file(let name, let filename, let mimeType, _):
                lines.append("  -F " + quote("\(name)=@\(filename);type=\(mimeType)"))
            }
        }
        return lines.joined(separator: " \\\n")
    }

    /// `curl` with the method, URL and headers.
    private static func commandLines(_ request: URLRequest, revealKey: Bool, skipping skipped: Set<String> = []) -> [String] {
        let method = request.httpMethod ?? "GET"
        let streaming = request.value(forHTTPHeaderField: "Accept") == "text/event-stream"
        var lines = ["curl -sS" + (streaming ? " -N" : "") + (method == "GET" ? "" : " -X \(method)") + " \(quote(request.url?.absoluteString ?? ""))"]
        let headers = (request.allHTTPHeaderFields ?? [:]).sorted { $0.key.lowercased() < $1.key.lowercased() }
        for (name, value) in headers {
            if skipped.contains(name.lowercased()) { continue }
            if name.lowercased() == "accept" && !streaming { continue }
            var shown = value
            if !revealKey {
                if name.lowercased() == "authorization", value.hasPrefix("Bearer ") {
                    shown = "Bearer \(keyPlaceholder)"
                } else if name.lowercased() == "x-api-key" {
                    shown = keyPlaceholder
                }
            }
            // Double quotes so $GUEEE_API_KEY expands in the shell.
            let needsExpansion = shown.contains(keyPlaceholder)
            lines.append("  -H " + (needsExpansion ? doubleQuote("\(name): \(shown)") : quote("\(name): \(shown)")))
        }
        return lines
    }

    static func quote(_ string: String) -> String {
        "'" + string.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    static func doubleQuote(_ string: String) -> String {
        "\"" + string.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"").replacingOccurrences(of: "`", with: "\\`") + "\""
    }

    /// A 1×1 PNG used in the image example and the vision test.
    public static let tinyPNG = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==")!

    /// Example tool for the tool-calling example and test.
    public static let exampleTool = ToolDefinition(
        name: "get_current_time",
        description: "Returns the current time in a given IANA time zone.",
        parameters: [
            "type": "object",
            "properties": ["timezone": ["type": "string", "description": "IANA time zone, e.g. Europe/Paris"]],
            "required": ["timezone"],
        ],
        sourceKind: .mcp,
        sourceID: "example",
        sourceName: "example"
    )

    /// The curl examples shown in a connection's **curl** tab.
    public static func examples(
        connection: ServerConnection,
        apiKey: String?,
        model: String?,
        settings: EffectiveSettings,
        revealKey: Bool = false
    ) -> [CurlExample] {
        // On-device models aren't reached over HTTP.
        if connection.isOnDevice { return [] }
        let effectiveKey = apiKey ?? (connection.requiresAPIKey ? "KEY" : nil)
        let provider = ProviderFactory.make(connection: connection, apiKey: effectiveKey)
        var examples: [CurlExample] = []
        func add(_ id: String, _ title: String, _ request: URLRequest?, note: String? = nil) {
            guard let request else { return }
            examples.append(CurlExample(id: id, title: title, command: render(request, revealKey: revealKey), note: note))
        }
        func get(_ url: URL) -> URLRequest {
            var request = URLRequest(url: url)
            RequestHeaders.apply(to: &request, connection: connection, apiKey: effectiveKey)
            request.setValue(nil, forHTTPHeaderField: "Content-Type")
            return request
        }

        add("models", "List models", get(connection.apiURL("/models")))

        let hello = [ChatMessage.text(.user, "Hello! Reply with one short sentence.")]
        var system = hello
        if let prompt = settings.systemPrompt { system.insert(.text(.system, prompt), at: 0) }

        add("chat", "Chat", try? provider.makeURLRequest(ChatRequest(model: model, messages: system, settings: settings, stream: false)))
        add("chat-stream", "Chat (streaming)", try? provider.makeURLRequest(ChatRequest(model: model, messages: system, settings: settings, stream: true)))

        // Thinking with the model's first and last menu choices, e.g. Off and On.
        let menu = settings.thinkingMenu
        if let first = menu.items.first, let last = menu.items.last, first != last {
            for item in [first, last] {
                var choice = settings
                choice.thinking = item.id
                add("thinking-\(item.id)", "Thinking: \(item.label)", try? provider.makeURLRequest(ChatRequest(model: model, messages: hello, settings: choice)))
            }
        }

        let imageMessage = ChatMessage(role: .user, content: [.text("What color is this image?"), .image(data: tinyPNG, mimeType: "image/png")])
        add("image", "Chat with an image", try? provider.makeURLRequest(ChatRequest(model: model, messages: [imageMessage], settings: settings)),
            note: "Needs a model that takes images.")

        let toolMessage = ChatMessage.text(.user, "What time is it in Tokyo?")
        add("tools", "Chat with tools", try? provider.makeURLRequest(ChatRequest(model: model, messages: [toolMessage], settings: settings, tools: [exampleTool])),
            note: "Needs a model and server that support tool calls.")

        if connection.apiStyle == .openAIChat {
            let images = ImageGenerationClient(connection: connection, apiKey: effectiveKey)
            let generate = ImageRequest(model: model, prompt: "A red cube on a white table", options: settings.image)
            add("image-generate", "Generate an image", try? images.makeURLRequest(generate),
                note: "Needs an image model served through the OpenAI Images API. The image comes back base64-encoded in data[].b64_json.")
            var edit = generate
            edit.prompt = "Make the cube blue"
            edit.images = [ImageInput(data: tinyPNG, mimeType: "image/png", name: "image.png")]
            if let request = try? images.makeURLRequest(edit) {
                examples.append(CurlExample(
                    id: "image-edit",
                    title: "Edit an image",
                    command: render(request, form: ImageGenerationClient.formFields(for: edit), revealKey: revealKey),
                    note: "Reads image.png from the current directory."
                ))
            }
        }
        return examples
    }
}
