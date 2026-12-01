import Foundation

/// A model in the on-device library: a Hugging Face repository with MLX weights.
public struct LocalModelEntry: Identifiable, Codable, Sendable, Hashable {
    /// Hugging Face repository, e.g. `mlx-community/Qwen3.5-4B-4bit`.
    public var repo: String
    /// Folder inside the repository for repos that publish several variants (`4bit`).
    public var subdirectory: String?
    public var name: String
    public var summary: String
    /// Size of the weights to download, in bytes (from Hugging Face when the catalog was written).
    public var weightBytes: Int64
    public var vision: Bool
    public var tools: Bool
    public var thinking: Bool
    public var isRecommended: Bool

    /// The model ID used in workspaces: the repo, plus the variant folder when there is one.
    public var id: String { subdirectory.map { "\(repo)/\($0)" } ?? repo }

    public init(
        repo: String,
        subdirectory: String? = nil,
        name: String,
        summary: String,
        weightBytes: Int64,
        vision: Bool = false,
        tools: Bool = false,
        thinking: Bool = false,
        isRecommended: Bool = false
    ) {
        self.repo = repo
        self.subdirectory = subdirectory
        self.name = name
        self.summary = summary
        self.weightBytes = weightBytes
        self.vision = vision
        self.tools = tools
        self.thinking = thinking
        self.isRecommended = isRecommended
    }

    /// A model the user typed in: `org/name` or `org/name/subfolder`.
    public static func custom(_ input: String) -> LocalModelEntry? {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["https://huggingface.co/", "http://huggingface.co/", "huggingface.co/", "hf.co/"] where text.lowercased().hasPrefix(prefix) {
            text.removeFirst(prefix.count)
        }
        if let range = text.range(of: "/tree/main/") {
            text = text.replacingCharacters(in: range, with: "/")
        }
        while text.hasSuffix("/") { text.removeLast() }
        let parts = text.split(separator: "/").map(String.init)
        guard parts.count == 2 || parts.count == 3,
              parts.allSatisfy({ part in !part.isEmpty && part.allSatisfy { $0.isLetter || $0.isNumber || "-_.".contains($0) } }),
              !parts.contains(".."), !parts.contains(".")
        else { return nil }
        let repo = parts[0] + "/" + parts[1]
        return LocalModelEntry(repo: repo, subdirectory: parts.count == 3 ? parts[2] : nil, name: ModelNameFormatter.shortName(repo), summary: "Added by ID", weightBytes: 0)
    }
}

/// Models chosen for iPhones with 8–12 GB of memory, all supported by mlx-swift-lm 3.32. Sizes
/// are the 4-bit weights on Hugging Face (checked December 2026); a model also needs memory for
/// its context while it runs.
public enum LocalModelCatalog {
    /// Apple's built-in on-device model (Foundation Models), listed under the on-device server.
    public static let appleModelID = "apple.system"

    public static let entries: [LocalModelEntry] = [
        LocalModelEntry(repo: "mlx-community/Qwen3.5-4B-4bit", name: "Qwen3.5 4B",
                        summary: "Best all-round quality that fits comfortably. Images, thinking and tools.",
                        weightBytes: 3_034_300_695, vision: true, tools: true, thinking: true, isRecommended: true),
        LocalModelEntry(repo: "mlx-community/Qwen3.5-2B-4bit", name: "Qwen3.5 2B",
                        summary: "Fast, with images and thinking.",
                        weightBytes: 1_720_000_000, vision: true, tools: true, thinking: true, isRecommended: true),
        LocalModelEntry(repo: "mlx-community/Qwen3.5-0.8B-4bit", name: "Qwen3.5 0.8B",
                        summary: "Tiny and quick, for short tasks.",
                        weightBytes: 630_000_000, vision: true, tools: true, thinking: true),
        LocalModelEntry(repo: "mlx-community/gemma-4-e2b-it-4bit", name: "Gemma 4 E2B",
                        summary: "Google's on-device model, with images.",
                        weightBytes: 3_550_670_554, vision: true, tools: true, thinking: true),
        LocalModelEntry(repo: "LiquidAI/LFM2.5-8B-A1B-MLX-4bit", name: "LFM2.5 8B-A1B",
                        summary: "Mixture of experts: large model knowledge at small-model speed. Tools.",
                        weightBytes: 4_830_000_000, tools: true),
        LocalModelEntry(repo: "LiquidAI/LFM2.5-2.6B-MLX", subdirectory: "4bit", name: "LFM2.5 2.6B",
                        summary: "Very fast, follows instructions well. Tools and thinking.",
                        weightBytes: 1_583_152_892, tools: true, thinking: true),
        LocalModelEntry(repo: "mlx-community/LFM2.5-VL-1.6B-4bit", name: "LFM2.5 VL 1.6B",
                        summary: "Small and fast, with images.",
                        weightBytes: 1_490_000_000, vision: true),
        LocalModelEntry(repo: "mlx-community/SmolLM3-3B-4bit", name: "SmolLM3 3B",
                        summary: "Open-data model with a thinking on/off switch.",
                        weightBytes: 1_730_000_000, tools: true, thinking: true),
        LocalModelEntry(repo: "mlx-community/Ministral-3-3B-Instruct-2512-4bit", name: "Ministral 3 3B",
                        summary: "Mistral's small model, with images.",
                        weightBytes: 2_750_000_000, vision: true, tools: true),
        LocalModelEntry(repo: "mlx-community/gemma-4-e4b-it-4bit", name: "Gemma 4 E4B",
                        summary: "Larger Gemma 4. Needs more memory than most iPhones give an app.",
                        weightBytes: 5_150_000_000, vision: true, tools: true, thinking: true),
        LocalModelEntry(repo: "mlx-community/Qwen3.5-9B-4bit", name: "Qwen3.5 9B",
                        summary: "Highest quality. Needs more memory than most iPhones give an app.",
                        weightBytes: 5_950_000_000, vision: true, tools: true, thinking: true),
    ]

    public static func entry(id: String) -> LocalModelEntry? {
        entries.first { $0.id == id }
    }
}

/// Whether a model's weights fit in the memory the app can use.
public enum MemoryFit: Sendable, Hashable {
    case fits
    /// Loads only with little to spare; long chats may run out of memory.
    case tight
    case tooBig

    /// Memory a model needs while running: the weights plus room for its context and buffers.
    public static func runtimeBytes(weightBytes: Int64) -> Int64 {
        weightBytes + max(400_000_000, weightBytes / 6)
    }

    public static func check(weightBytes: Int64, availableBytes: Int64) -> MemoryFit {
        guard weightBytes > 0, availableBytes > 0 else { return .fits }
        let needed = runtimeBytes(weightBytes: weightBytes)
        if needed <= availableBytes * 8 / 10 { return .fits }
        if needed <= availableBytes { return .tight }
        return .tooBig
    }
}

/// A file in a Hugging Face repository (`/api/models/{repo}/tree/main?recursive=true`).
public struct HubFile: Sendable, Hashable, Codable {
    public var path: String
    public var size: Int64

    public init(path: String, size: Int64) {
        self.path = path
        self.size = size
    }

    /// Parses the tree listing; LFS files report their real size under `lfs.size`.
    public static func parseTree(_ data: Data) throws -> [HubFile] {
        let json = try JSONValue.parse(data)
        guard let items = json.arrayValue else { throw InferenceError.invalidResponse("Expected a file list from Hugging Face.") }
        return items.compactMap { item in
            guard item["type"]?.stringValue == "file", let path = item["path"]?.stringValue else { return nil }
            let size = item["lfs"]?["size"]?.intValue ?? item["size"]?.intValue ?? 0
            return HubFile(path: path, size: Int64(size))
        }
    }

    /// The files a model needs: weights, configuration, tokenizer and chat template. Inside
    /// `subdirectory` when given; otherwise top-level files only (variant folders are skipped).
    public static func modelFiles(_ files: [HubFile], subdirectory: String?) -> [HubFile] {
        let prefix = subdirectory.map { $0.hasSuffix("/") ? $0 : $0 + "/" }
        return files.filter { file in
            let relative: Substring
            if let prefix {
                guard file.path.hasPrefix(prefix) else { return false }
                relative = file.path.dropFirst(prefix.count)
            } else {
                relative = Substring(file.path)
            }
            guard !relative.contains("/") else { return false }
            let name = relative.lowercased()
            if name.hasPrefix(".") || name.hasPrefix("readme") || name.hasPrefix("license") { return false }
            return name.hasSuffix(".safetensors") || name.hasSuffix(".json") || name.hasSuffix(".jinja")
                || name.hasSuffix(".model") || name.hasSuffix(".tiktoken") || name == "merges.txt" || name == "vocab.txt"
        }
    }

    /// Path inside the local model folder (without the variant folder).
    public func localPath(subdirectory: String?) -> String {
        guard let subdirectory else { return path }
        let prefix = subdirectory.hasSuffix("/") ? subdirectory : subdirectory + "/"
        return path.hasPrefix(prefix) ? String(path.dropFirst(prefix.count)) : path
    }
}

/// What a model's `config.json` says.
public struct LocalModelConfig: Sendable, Hashable {
    public var modelType: String?
    public var contextLength: Int?
    public var hasVision: Bool

    public init(modelType: String? = nil, contextLength: Int? = nil, hasVision: Bool = false) {
        self.modelType = modelType
        self.contextLength = contextLength
        self.hasVision = hasVision
    }

    public static func parse(_ data: Data) -> LocalModelConfig {
        guard let json = try? JSONValue.parse(data) else { return LocalModelConfig() }
        let text = json["text_config"]
        let context = json["max_position_embeddings"]?.intValue
            ?? text?["max_position_embeddings"]?.intValue
            ?? json["max_sequence_length"]?.intValue
        let vision = json["vision_config"] != nil && json["vision_config"]?.isNull == false
        return LocalModelConfig(modelType: json["model_type"]?.stringValue, contextLength: context, hasVision: vision)
    }
}

/// Renders a chat as plain text, for models that take a single prompt (Apple's on-device model).
public enum ChatHistoryText {
    /// The system prompt, and the conversation as "User:" / "Assistant:" turns ending with the
    /// latest user message. Older turns are dropped to stay within `characterLimit`.
    public static func render(_ messages: [ChatMessage], characterLimit: Int = 12_000) -> (instructions: String?, prompt: String) {
        let system = messages.filter { $0.role == .system }.map(\.text).joined(separator: "\n\n")
        let turns = messages.filter { $0.role == .user || $0.role == .assistant }
        guard let last = turns.last else { return (system.isEmpty ? nil : system, "") }
        var lines: [String] = []
        var used = last.text.count
        for message in turns.dropLast().reversed() {
            let line = (message.role == .user ? "User: " : "Assistant: ") + message.text
            if used + line.count > characterLimit { break }
            used += line.count
            lines.insert(line, at: 0)
        }
        let prompt: String
        if lines.isEmpty {
            prompt = last.text
        } else {
            prompt = "Conversation so far:\n\n" + lines.joined(separator: "\n\n") + "\n\nUser: " + last.text
        }
        return (system.isEmpty ? nil : system, prompt)
    }
}

/// Sampling defaults a model ships in `generation_config.json`, used when the user hasn't set a
/// value (on-device models; servers apply their own).
public enum GenerationDefaults {
    public static func parse(_ data: Data) -> SamplingSettings {
        guard let json = try? JSONValue.parse(data) else { return SamplingSettings() }
        var settings = SamplingSettings()
        let keys: [(String, SamplingKey)] = [
            ("temperature", .temperature),
            ("top_p", .topP),
            ("top_k", .topK),
            ("min_p", .minP),
            ("repetition_penalty", .repetitionPenalty),
        ]
        for (name, key) in keys {
            guard let value = json[name], let number = value.doubleValue else { continue }
            settings[key] = key == .topK ? .int(Int(number)) : .double(number)
        }
        // Sampling is off in the file when `do_sample` is false: greedy decoding.
        if json["do_sample"]?.boolValue == false { settings[.temperature] = .double(0) }
        return settings
    }
}
