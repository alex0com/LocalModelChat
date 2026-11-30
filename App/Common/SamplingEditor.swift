import GueeeCore
import SwiftUI

/// One sampling setting in a list: name, effective value and where it comes from. Tapping opens
/// an editor page.
struct SamplingRow: View {
    let key: SamplingKey
    /// The value set at this level (nil = not set here).
    let value: SamplingValue?
    /// The value that will be used, with its source.
    let resolved: ResolvedValue?
    let onChange: (SamplingValue?) -> Void

    var body: some View {
        NavigationLink {
            SamplingValueEditor(key: key, value: value, resolved: resolved, onChange: onChange)
        } label: {
            LabeledContent {
                HStack(spacing: 6) {
                    Text(displayValue)
                        .monospacedDigit()
                        .foregroundStyle(value != nil ? .primary : .secondary)
                    if let badge {
                        SourceBadge(text: badge, isUser: value != nil)
                    }
                }
            } label: {
                Text(key.label)
            }
        }
        .swipeActions(edge: .trailing) {
            if value != nil {
                Button("Reset", systemImage: "arrow.uturn.backward") { onChange(nil) }
                    .tint(.gray)
            }
        }
    }

    private var displayValue: String {
        if let value { return value.displayString }
        if let resolved { return resolved.value.displayString }
        return "not sent"
    }

    private var badge: String? {
        if value != nil { return "set here" }
        guard let resolved else { return nil }
        return resolved.source.label
    }
}

/// "profile", "server", "set here"…
struct SourceBadge: View {
    let text: String
    var isUser = false

    var body: some View {
        Text(text)
            .font(.caption2.weight(.medium))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .foregroundStyle(isUser ? Color.accentColor : .secondary)
            .background((isUser ? Color.accentColor : Color.secondary).opacity(0.14), in: Capsule())
    }
}

/// Edits one sampling value: slider, number, toggle or a list of strings.
struct SamplingValueEditor: View {
    let key: SamplingKey
    let value: SamplingValue?
    let resolved: ResolvedValue?
    let onChange: (SamplingValue?) -> Void

    @State private var number: Double = 0
    @State private var text = ""
    @State private var flag = false
    @State private var strings: [String] = []
    @State private var newString = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            Section {
                switch key.kind {
                case .double(let range, let step):
                    HStack {
                        Slider(value: $number, in: range, step: step) { Text(key.label) }
                            .onChange(of: number) { _, new in
                                text = SamplingValue.double(new).displayString
                            }
                        TextField("Value", text: $text)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 80)
                            .monospacedDigit()
                            .onSubmit(commitText)
                    }
                case .int(let range):
                    HStack {
                        TextField("Value", text: $text)
                            .keyboardType(.numbersAndPunctuation)
                            .monospacedDigit()
                            .onSubmit(commitText)
                        Stepper("", value: Binding(get: { Int(number) }, set: { number = Double($0); text = String($0) }), in: range)
                            .labelsHidden()
                    }
                case .bool:
                    Toggle(key.label, isOn: $flag)
                case .strings:
                    ForEach(strings.indices, id: \.self) { index in
                        Text(strings[index].debugDescription)
                            .font(.body.monospaced())
                    }
                    .onDelete { strings.remove(atOffsets: $0) }
                    HStack {
                        TextField("Add", text: $newString)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .onSubmit(addString)
                        Button("Add", action: addString)
                            .disabled(newString.isEmpty)
                    }
                }
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text(key.help)
                    if let resolved, value == nil {
                        Text("Without a value here, \(resolved.value.displayString) from the \(resolved.source.label) is used.")
                    } else if value == nil {
                        Text("Without a value, nothing is sent and the server decides.")
                    }
                    if let server = resolved?.serverValue, resolved?.disagreesWithServer == true {
                        Text("The server's own default is \(server.displayString).")
                    }
                }
            }

            if value != nil {
                Section {
                    Button("Remove Value", role: .destructive) {
                        onChange(nil)
                        dismiss()
                    }
                }
            }
        }
        .navigationTitle(key.label)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") {
                    commit()
                    dismiss()
                }
            }
        }
        .onAppear(perform: loadInitial)
    }

    private func loadInitial() {
        let start = value ?? resolved?.value
        switch start {
        case .double(let v): number = v
        case .int(let v): number = Double(v)
        case .bool(let v): flag = v
        case .strings(let v): strings = v
        case nil:
            if case .double(let range, _) = key.kind { number = range.lowerBound }
        }
        if let start { text = start.displayString }
    }

    private func commitText() {
        let cleaned = text.replacingOccurrences(of: ",", with: ".")
        if let parsed = Double(cleaned) { number = parsed }
    }

    private func addString() {
        guard !newString.isEmpty else { return }
        strings.append(newString.replacingOccurrences(of: "\\n", with: "\n"))
        newString = ""
    }

    private func commit() {
        commitText()
        switch key.kind {
        case .double(let range, _):
            onChange(.double(min(max(number, range.lowerBound), range.upperBound)))
        case .int(let range):
            onChange(.int(min(max(Int(number.rounded()), range.lowerBound), range.upperBound)))
        case .bool:
            onChange(.bool(flag))
        case .strings:
            onChange(strings.isEmpty ? nil : .strings(strings))
        }
        Haptics.tap()
    }
}

/// Sampling, thinking, system prompt and extra JSON for one level (server, model or chat).
struct SettingsLevelSections: View {
    let sampling: SamplingSettings
    let thinking: ThinkingLevel?
    let systemPrompt: String?
    let extraJSON: String?
    let effective: EffectiveSettings?
    let engine: EngineKind
    let onSampling: (SamplingKey, SamplingValue?) -> Void
    let onThinking: (ThinkingLevel?) -> Void
    let onSystemPrompt: (String?) -> Void
    let onExtraJSON: (String?) -> Void

    var body: some View {
        Section {
            Picker("Thinking", selection: Binding(get: { thinking }, set: { onThinking($0) })) {
                Text(inheritedThinkingLabel).tag(ThinkingLevel?.none)
                ForEach(ThinkingLevel.allCases) { level in
                    Text(level.label).tag(ThinkingLevel?.some(level))
                }
            }
        } footer: {
            Text("How much the model thinks before answering, on models that support it.")
        }

        Section {
            NavigationLink {
                SystemPromptEditor(text: systemPrompt ?? "", inherited: thinkingInheritedPrompt, onSave: onSystemPrompt)
            } label: {
                LabeledContent("System Prompt") {
                    Text(systemPrompt?.isEmpty == false ? systemPrompt! : (effective?.systemPrompt.map { "Inherited: \($0)" } ?? "None"))
                        .lineLimit(1)
                        .foregroundStyle(.secondary)
                }
            }
        }

        Section("Sampling") {
            ForEach(SamplingKey.displayOrder.filter { !$0.isAdvanced && engine.capabilities.samplingKeys.contains($0) }) { key in
                SamplingRow(key: key, value: sampling[key], resolved: effective?[key]) { onSampling(key, $0) }
            }
            NavigationLink("Advanced Sampling") {
                Form {
                    Section {
                        ForEach(SamplingKey.displayOrder.filter { $0.isAdvanced && engine.capabilities.samplingKeys.contains($0) }) { key in
                            SamplingRow(key: key, value: sampling[key], resolved: effective?[key]) { onSampling(key, $0) }
                        }
                    } footer: {
                        Text("Only settings that \(engine.displayName) accepts are shown.")
                    }
                    Section {
                        NavigationLink {
                            ExtraJSONEditor(text: extraJSON ?? "", onSave: onExtraJSON)
                        } label: {
                            LabeledContent("Extra JSON", value: extraJSON?.isEmpty == false ? "Set" : "None")
                        }
                    } footer: {
                        Text("Merged into every request body, for server options the app doesn't know about.")
                    }
                }
                .navigationTitle("Advanced Sampling")
            }
        }
    }

    private var inheritedThinkingLabel: String {
        guard let effective, effective.thinkingSource != nil else { return "Default" }
        return "Inherited (\(effective.thinking.label))"
    }

    private var thinkingInheritedPrompt: String? {
        systemPrompt == nil ? effective?.systemPrompt : nil
    }
}

struct SystemPromptEditor: View {
    @State var text: String
    let inherited: String?
    let onSave: (String?) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            Section {
                TextEditor(text: $text)
                    .frame(minHeight: 220)
            } footer: {
                if let inherited, text.isEmpty {
                    Text("Empty: the inherited prompt is used: “\(inherited)”")
                } else {
                    Text("Sent at the start of every chat.")
                }
            }
            if !text.isEmpty {
                Section {
                    Button("Clear", role: .destructive) { text = "" }
                }
            }
        }
        .navigationTitle("System Prompt")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") {
                    onSave(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : text)
                    dismiss()
                }
            }
        }
    }
}

struct ExtraJSONEditor: View {
    @State var text: String
    let onSave: (String?) -> Void
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            Section {
                TextEditor(text: $text)
                    .font(.body.monospaced())
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .frame(minHeight: 200)
            } footer: {
                if let error {
                    Text(error).foregroundStyle(.red)
                } else {
                    Text("A JSON object, for example {\"cache_prompt\": true}.")
                }
            }
        }
        .navigationTitle("Extra JSON")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") {
                    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if trimmed.isEmpty {
                        onSave(nil)
                        dismiss()
                        return
                    }
                    do {
                        let parsed = try JSONValue.parse(trimmed)
                        guard parsed.objectValue != nil else { throw InferenceError.invalidRequest("Use a JSON object: { … }") }
                        onSave(trimmed)
                        dismiss()
                    } catch {
                        self.error = error.localizedDescription
                    }
                }
            }
        }
    }
}
