import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum ChatTemplateSourceError: Error, LocalizedError, Equatable {
    case invalidAddress
    case notFound(String)
    case noTemplate

    public var errorDescription: String? {
        switch self {
        case .invalidAddress: "Enter a Hugging Face model (org/name), a link to it, or a link to a template file."
        case .notFound(let detail): "No chat template was found there. \(detail)"
        case .noTemplate: "The file has no chat_template."
        }
    }
}

/// Finds a model's chat template from a Hugging Face model name or link, or any URL to a
/// `.jinja` file or `tokenizer_config.json`.
public enum ChatTemplateSource {
    /// Files to try for `input`, in order.
    public static func candidateURLs(for input: String) -> [URL] {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        // org/name
        if !trimmed.contains("://"), !trimmed.contains(" "), trimmed.split(separator: "/").count == 2 {
            return repoFiles(String(trimmed))
        }
        guard var components = URLComponents(string: trimmed.contains("://") ? trimmed : "https://" + trimmed),
              let host = components.host?.lowercased()
        else { return [] }

        if host == "huggingface.co" || host == "www.huggingface.co" || host == "hf.co" {
            let parts = components.path.split(separator: "/").map(String.init)
            // org/name/blob/rev/path… → org/name/resolve/rev/path…
            if parts.count >= 4, ["blob", "resolve", "raw"].contains(parts[2]) {
                components.host = "huggingface.co"
                components.path = "/" + ([parts[0], parts[1], "resolve"] + parts[3...]).joined(separator: "/")
                components.query = nil
                return components.url.map { [$0] } ?? []
            }
            if parts.count >= 2 {
                return repoFiles(parts[0] + "/" + parts[1])
            }
            return []
        }
        return components.url.map { [$0] } ?? []
    }

    static func repoFiles(_ repo: String) -> [URL] {
        ["chat_template.jinja", "tokenizer_config.json"].compactMap { URL(string: "https://huggingface.co/\(repo)/resolve/main/\($0)") }
    }

    /// The template in a downloaded file: a `.jinja` file as is, or the `chat_template` of a
    /// `tokenizer_config.json` (the "default" one when there are several).
    public static func template(from data: Data) throws -> String {
        let text = String(decoding: data, as: UTF8.self)
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("{\""), let json = try? JSONValue.parse(data) {
            if let template = json["chat_template"]?.stringValue { return template }
            if let list = json["chat_template"]?.arrayValue {
                let named = list.first { $0["name"]?.stringValue == "default" } ?? list.first
                if let template = named?["template"]?.stringValue { return template }
            }
            throw ChatTemplateSourceError.noTemplate
        }
        guard trimmed.contains("{%") || trimmed.contains("{{") else { throw ChatTemplateSourceError.noTemplate }
        return text
    }

    /// Downloads the template for `input`, trying each candidate file in turn.
    public static func fetch(_ input: String, http: HTTPClient = URLSessionHTTPClient.shared) async throws -> (template: String, url: URL) {
        let urls = candidateURLs(for: input)
        guard !urls.isEmpty else { throw ChatTemplateSourceError.invalidAddress }
        var lastProblem = ""
        for url in urls {
            var request = URLRequest(url: url)
            request.timeoutInterval = 20
            do {
                let (data, response) = try await http.data(for: request)
                guard response.isSuccess else {
                    lastProblem = response.statusCode == 401 || response.statusCode == 403
                        ? "The model may be gated; open its page in a browser, accept its terms, and paste the template instead."
                        : "\(url.lastPathComponent): HTTP \(response.statusCode)."
                    continue
                }
                return (try template(from: data), url)
            } catch let error as ChatTemplateSourceError {
                lastProblem = error.localizedDescription
            } catch {
                lastProblem = InferenceError.from(error).localizedDescription
            }
        }
        throw ChatTemplateSourceError.notFound(lastProblem)
    }
}
