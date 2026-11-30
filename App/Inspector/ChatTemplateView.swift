import GueeeCore
import SwiftUI

/// The model's chat template, used only to learn how it switches thinking: download it from
/// Hugging Face or paste it, check what was found, and use it for this model.
struct ChatTemplateView: View {
    let workspace: WorkspaceModel

    @State private var address = ""
    @State private var pasted = ""
    @State private var isLoading = false
    @State private var error: String?
    /// A result waiting for Use or Discard.
    @State private var found: TemplateThinking?
    @State private var newLevel = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            if let found {
                ThinkingTemplateSummary(thinking: found)
                if case .variable = found.mechanism, found.options.allSatisfy({ $0.value.stringValue != nil }) {
                    levelEditor
                }
                Section {
                    Button("Use for \(workspace.displayName)") { use(found) }
                    Button("Discard", role: .destructive) { self.found = nil }
                }
            } else if let current = workspace.workspace.thinkingTemplate {
                ThinkingTemplateSummary(thinking: current)
                Section {
                    Button("Remove Template", role: .destructive) {
                        workspace.updateWorkspace { $0.thinkingTemplate = nil }
                        Haptics.tap()
                    }
                } footer: {
                    Text("Without a template, Thinking offers Off, Low, Medium and High, sent as reasoning_effort.")
                }
            }

            if found == nil {
                Section {
                    TextField(modelPlaceholder, text: $address)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .submitLabel(.go)
                        .onSubmit(download)
                    Button {
                        download()
                    } label: {
                        HStack {
                            Text("Download")
                            if isLoading { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(address.trimmingCharacters(in: .whitespaces).isEmpty || isLoading)
                } header: {
                    Text(workspace.workspace.thinkingTemplate == nil ? "From Hugging Face" : "Replace from Hugging Face")
                } footer: {
                    Text("A model name like Qwen/Qwen3-8B, a link to its page, or a link to its chat_template.jinja or tokenizer_config.json.")
                }

                Section {
                    PlainTextEditor(text: $pasted, textStyle: .caption1)
                        .frame(minHeight: 140)
                    Button("Analyze Pasted Template") { analyze(pasted, origin: "Pasted") }
                        .disabled(pasted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                } header: {
                    Text("Or Paste the Template")
                }
            }

            if let error {
                Section {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
            }
        }
        .navigationTitle("Chat Template")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if address.isEmpty, workspace.workspace.modelID.split(separator: "/").count == 2 {
                address = workspace.workspace.modelID
            }
        }
    }

    private var modelPlaceholder: String { "Qwen/Qwen3-8B" }

    /// Add or remove levels when the template takes free text (gpt-oss).
    private var levelEditor: some View {
        Section {
            ForEach(found?.options ?? []) { option in
                Text(option.value.stringValue ?? option.label)
                    .font(.body.monospaced())
            }
            .onDelete { offsets in
                found?.options.remove(atOffsets: offsets)
            }
            HStack {
                TextField("Add a level, e.g. minimal", text: $newLevel)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onSubmit(addLevel)
                Button("Add", action: addLevel)
                    .disabled(newLevel.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        } header: {
            Text("Levels")
        } footer: {
            Text("The values sent for the template's variable. Swipe to remove one.")
        }
    }

    private func addLevel() {
        let value = newLevel.trimmingCharacters(in: .whitespaces)
        guard !value.isEmpty, var thinking = found, !thinking.options.contains(where: { $0.value.stringValue == value }) else { return }
        thinking.options.append(.init(label: ThinkingTemplateAnalyzer.label(for: .string(value)), value: .string(value)))
        found = thinking
        newLevel = ""
    }

    private func download() {
        let input = address
        error = nil
        isLoading = true
        Task {
            defer { isLoading = false }
            do {
                let result = try await ChatTemplateSource.fetch(input)
                analyze(result.template, origin: result.url.absoluteString)
            } catch {
                self.error = error.localizedDescription
                Haptics.error()
            }
        }
    }

    private func analyze(_ template: String, origin: String) {
        error = nil
        do {
            found = try ThinkingTemplateAnalyzer.analyze(template, origin: origin)
            Haptics.success()
        } catch {
            self.error = error.localizedDescription
            Haptics.error()
        }
    }

    private func use(_ thinking: TemplateThinking) {
        workspace.updateWorkspace { $0.thinkingTemplate = thinking }
        found = nil
        Haptics.success()
        dismiss()
    }
}

/// What an analyzed template does about thinking.
struct ThinkingTemplateSummary: View {
    let thinking: TemplateThinking

    var body: some View {
        Section {
            LabeledContent("Switch", value: switchDescription)
            if !thinking.options.isEmpty {
                LabeledContent("Options", value: thinking.options.map(\.label).joined(separator: ", "))
            }
            if let label = thinking.defaultLabel {
                LabeledContent("When Nothing Is Sent", value: label)
            }
            if let open = thinking.openTag, let close = thinking.closeTag {
                LabeledContent("Reasoning Tags", value: "\(open) … \(close)")
            }
            if thinking.startsOpen || thinking.options.contains(where: \.startsOpen) {
                LabeledContent("Starts Inside the Tag", value: startsOpenDescription)
            }
            if thinking.sendTopLevel, case .variable(let name) = thinking.mechanism {
                LabeledContent("Also Sent as", value: name)
            }
            if let source = thinking.source {
                LabeledContent("Source") {
                    Text(source)
                        .font(.caption)
                        .lineLimit(2)
                        .textSelection(.enabled)
                }
            }
        } header: {
            Text("Thinking")
        } footer: {
            if !thinking.notes.isEmpty {
                Text(thinking.notes.joined(separator: " "))
            }
        }
    }

    private var switchDescription: String {
        switch thinking.mechanism {
        case .variable(let name): "chat_template_kwargs.\(name)"
        case .promptSwitch: "Text in the system prompt"
        case .none: thinking.summary
        }
    }

    private var startsOpenDescription: String {
        let labels = thinking.options.filter(\.startsOpen).map(\.label)
        if labels.isEmpty || labels.count == thinking.options.count { return "Yes" }
        return "With " + labels.joined(separator: ", ")
    }
}
