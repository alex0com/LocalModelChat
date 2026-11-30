import Foundation
import Testing
@testable import GueeeCore

/// Chat templates of recent models (Fixtures/templates, from each model's Hugging Face repo) and
/// what the analyzer should find in them.
@Suite("Thinking from chat templates")
struct TemplateThinkingTests {
    static func analyze(_ name: String) throws -> TemplateThinking {
        let url = try #require(Bundle.module.url(forResource: name, withExtension: "jinja", subdirectory: "Fixtures/templates"))
        return try ThinkingTemplateAnalyzer.analyze(String(contentsOf: url, encoding: .utf8))
    }

    static func labels(_ result: TemplateThinking) -> [String] { result.options.map(\.label) }

    @Test(arguments: [
        // Model, variable, default
        ("qwen3", "enable_thinking", "On"),
        ("glm-4.5", "enable_thinking", "On"),
        ("smollm3", "enable_thinking", "On"),
        ("deepseek-v3.1", "thinking", "Off"),
        ("granite-3.3", "thinking", "Off"),
        ("hermes-4", "thinking", "Off"),
    ])
    func onOffSwitches(model: String, variable: String, defaultLabel: String) throws {
        let result = try Self.analyze(model)
        #expect(result.mechanism == .variable(variable))
        #expect(Self.labels(result) == ["Off", "On"])
        #expect(result.option("Off")?.value == .bool(false))
        #expect(result.option("On")?.value == .bool(true))
        #expect(result.defaultLabel == defaultLabel)
        #expect(!result.sendTopLevel)
        #expect(result.openTag == "<think>" && result.closeTag == "</think>")
    }

    @Test func deepSeekOpensThinkTagWhenOn() throws {
        let result = try Self.analyze("deepseek-v3.1")
        #expect(result.option("On")?.startsOpen == true)
        #expect(result.option("Off")?.startsOpen == false)
        #expect(!result.startsOpen, "Off is the default")
        #expect(result.startsOpen(choice: "On"))
    }

    @Test func gptOSSEffortIsFreeText() throws {
        let result = try Self.analyze("gpt-oss")
        #expect(result.mechanism == .variable("reasoning_effort"))
        #expect(Self.labels(result) == ["Low", "Medium", "High"])
        #expect(result.option("High")?.value == .string("high"))
        #expect(result.defaultLabel == "Medium")
        #expect(result.sendTopLevel)
        #expect(result.notes.contains { $0.contains("accepts any value") })
        #expect(result.openTag == nil, "Harmony channels, not tags")
    }

    @Test func seedOSSBudgets() throws {
        let result = try Self.analyze("seed-oss")
        #expect(result.mechanism == .variable("thinking_budget"))
        #expect(result.defaultLabel == "Unlimited")
        #expect(result.option("Off")?.value == .int(0))
        #expect(result.option("4096 tokens")?.value == .int(4096))
        #expect(result.openTag == "<seed:think>" && result.closeTag == "</seed:think>")
    }

    @Test(arguments: [
        // Model, starts inside <think>
        ("qwen3-thinking-2507", true),
        ("minimax-m2", true),
        ("olmo-3-think", true),
        ("kimi-k2-thinking", false),
        ("phi-4-reasoning", false),
    ])
    func alwaysThinking(model: String, startsOpen: Bool) throws {
        let result = try Self.analyze(model)
        #expect(result.mechanism == .none)
        #expect(result.options.isEmpty)
        #expect(result.startsOpen == startsOpen)
        #expect(result.openTag == "<think>")
        #expect(result.summary == "Always thinks")
    }

    @Test func systemPromptSwitch() throws {
        let result = try Self.analyze("prompt-switch")
        #expect(result.mechanism == .promptSwitch)
        #expect(Self.labels(result) == ["Off", "On"])
        #expect(result.option("Off")?.value == .string("/no_think"))
        #expect(result.option("On")?.startsOpen == true)
        #expect(result.defaultLabel == "On")
    }

    @Test func listedValues() throws {
        let source = """
        {%- if reasoning_effort is not defined %}{%- set reasoning_effort = 'medium' %}{%- endif %}
        {%- for message in messages %}{{ message['role'] }}: {{ message['content'] }}
        {% endfor %}
        {%- if add_generation_prompt %}
        {%- if reasoning_effort == 'none' %}<think></think>{% elif reasoning_effort in ['low', 'medium'] %}<think>short{% elif reasoning_effort == 'xhigh' %}<think>long{% endif %}
        {%- endif %}
        """
        let result = try ThinkingTemplateAnalyzer.analyze(source)
        #expect(result.mechanism == .variable("reasoning_effort"))
        // low and medium give the same prompt, so only the first is kept.
        #expect(Self.labels(result) == ["None", "Low", "Xhigh"])
        #expect(result.defaultLabel == "Low", "medium renders like low")
        #expect(result.notes.isEmpty)
    }

    @Test func noThinkingAtAll() throws {
        let source = "{% for message in messages %}{{ message['content'] }}{% endfor %}{% if add_generation_prompt %}A:{% endif %}"
        let result = try ThinkingTemplateAnalyzer.analyze(source)
        #expect(result.mechanism == .none)
        #expect(!result.startsOpen && result.openTag == nil)
        #expect(result.summary == "No thinking switch")
    }

    @Test func brokenTemplate() {
        #expect(throws: TemplateAnalysisError.self) {
            try ThinkingTemplateAnalyzer.analyze("{% for message in messages %}")
        }
    }

    @Test func roundTrip() throws {
        let result = try Self.analyze("seed-oss")
        let data = try JSONEncoder().encode(result)
        #expect(try JSONDecoder().decode(TemplateThinking.self, from: data) == result)
    }
}

@Suite("Chat template sources")
struct ChatTemplateSourceTests {
    @Test func modelNamesAndRepoLinks() {
        let expected = [
            "https://huggingface.co/Qwen/Qwen3-8B/resolve/main/chat_template.jinja",
            "https://huggingface.co/Qwen/Qwen3-8B/resolve/main/tokenizer_config.json",
        ]
        for input in ["Qwen/Qwen3-8B", "https://huggingface.co/Qwen/Qwen3-8B", "huggingface.co/Qwen/Qwen3-8B/tree/main", " hf.co/Qwen/Qwen3-8B "] {
            #expect(ChatTemplateSource.candidateURLs(for: input).map(\.absoluteString) == expected, "\(input)")
        }
    }

    @Test func fileLinks() {
        #expect(ChatTemplateSource.candidateURLs(for: "https://huggingface.co/openai/gpt-oss-20b/blob/main/chat_template.jinja").map(\.absoluteString)
            == ["https://huggingface.co/openai/gpt-oss-20b/resolve/main/chat_template.jinja"])
        #expect(ChatTemplateSource.candidateURLs(for: "https://example.com/t.jinja").map(\.absoluteString) == ["https://example.com/t.jinja"])
        #expect(ChatTemplateSource.candidateURLs(for: "").isEmpty)
    }

    @Test func templateFromFiles() throws {
        #expect(try ChatTemplateSource.template(from: Data(#"{"chat_template": "{{ x }}", "eos_token": "<e>"}"#.utf8)) == "{{ x }}")
        let list = #"{"chat_template": [{"name": "tool_use", "template": "{{ t }}"}, {"name": "default", "template": "{{ d }}"}]}"#
        #expect(try ChatTemplateSource.template(from: Data(list.utf8)) == "{{ d }}")
        #expect(try ChatTemplateSource.template(from: Data("{%- for m in messages %}{% endfor %}".utf8)).hasPrefix("{%-"))
        #expect(throws: ChatTemplateSourceError.noTemplate) { try ChatTemplateSource.template(from: Data(#"{"eos_token": "x"}"#.utf8)) }
        #expect(throws: ChatTemplateSourceError.noTemplate) { try ChatTemplateSource.template(from: Data("<html>Not found</html>".utf8)) }
    }

    @Test func fetchTriesTheNextFile() async throws {
        let http = StubHTTPClient()
        http.set("/Qwen/Qwen3-8B/resolve/main/chat_template.jinja", status: 404, json: "{}")
        http.set("/Qwen/Qwen3-8B/resolve/main/tokenizer_config.json", json: #"{"chat_template": "{{ messages }}"}"#)
        let result = try await ChatTemplateSource.fetch("Qwen/Qwen3-8B", http: http)
        #expect(result.template == "{{ messages }}")
        #expect(result.url.lastPathComponent == "tokenizer_config.json")
    }

    @Test func gatedModelsExplainWhatToDo() async {
        let http = StubHTTPClient()
        http.set("/meta/model/resolve/main/chat_template.jinja", status: 401, json: "{}")
        http.set("/meta/model/resolve/main/tokenizer_config.json", status: 401, json: "{}")
        do {
            _ = try await ChatTemplateSource.fetch("meta/model", http: http)
            Issue.record("expected an error")
        } catch {
            #expect(error.localizedDescription.contains("gated"))
        }
    }
}
