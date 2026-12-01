import GueeeCore
import SwiftUI

/// Edits a saved server: address, key, headers, server-wide defaults, test and curl.
struct ServerEditorView: View {
    let connectionID: UUID

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var draft: ServerConnection?
    @State private var urlText = ""
    @State private var apiKey = ""
    @State private var keyChanged = false
    @State private var headerName = ""
    @State private var headerValue = ""

    var body: some View {
        Group {
            if let draft, draft.isOnDevice {
                onDeviceForm
            } else if draft != nil {
                form
            } else {
                ProgressView()
            }
        }
        .navigationTitle(draft?.name ?? "Server")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { save() }
                    .disabled(draft?.isOnDevice != true && URLBuilder.normalize(urlText) == nil)
            }
        }
        .onAppear(perform: loadDraft)
    }

    private var binding: Binding<ServerConnection> {
        Binding(get: { draft ?? ServerConnection.openAICompatible(baseURL: URL(string: "http://localhost")!) }, set: { draft = $0 })
    }

    /// The built-in on-device "server": a name and default settings, no address or key.
    @ViewBuilder
    private var onDeviceForm: some View {
        let connection = binding
        Form {
            Section {
                LabeledContent("Name") {
                    TextField("Name", text: connection.name)
                        .multilineTextAlignment(.trailing)
                }
                LabeledContent("Memory for Models", value: OnDeviceLibrary.bytes(app.onDevice.availableMemory))
                LabeledContent("Storage Used", value: OnDeviceLibrary.bytes(app.onDevice.storageUsed))
            } footer: {
                Text("Models here run on this device, with no network. Download and delete them in the model library (Get Models… under this section in the list).")
            }
            Section {
                NavigationLink("Sampling and System Prompt") {
                    Form {
                        SettingsLevelSections(
                            sampling: connection.wrappedValue.sampling,
                            thinking: nil,
                            systemPrompt: connection.wrappedValue.systemPrompt,
                            extraJSON: connection.wrappedValue.extraBodyJSON,
                            effective: nil,
                            onSampling: { key, value in draft?.sampling[key] = value },
                            onSystemPrompt: { draft?.systemPrompt = $0 },
                            onExtraJSON: { draft?.extraBodyJSON = $0 }
                        )
                    }
                    .navigationTitle("Default Settings")
                }
            } footer: {
                Text("Values you set here apply to every on-device model. Without a value, each model uses the defaults it came with.")
            }
        }
    }

    @ViewBuilder
    private var form: some View {
        let connection = binding
        Form {
            Section("Server") {
                LabeledContent("Name") {
                    TextField("Name", text: connection.name)
                        .multilineTextAlignment(.trailing)
                }
                Picker("API", selection: connection.apiStyle) {
                    ForEach(APIStyle.networkStyles, id: \.self) { Text($0.label).tag($0) }
                }
                LabeledContent("URL") {
                    TextField("http://192.168.1.20:8000", text: $urlText)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .multilineTextAlignment(.trailing)
                }
                LabeledContent("API Prefix") {
                    TextField("/v1", text: connection.apiPrefix)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .multilineTextAlignment(.trailing)
                }
                Picker("API", selection: connection.apiStyle) {
                    ForEach(APIStyle.networkStyles, id: \.self) { Text($0.label).tag($0) }
                }
                if let requestURL = chatRequestURL {
                    LabeledContent("Chat requests go to") {
                        Text(requestURL)
                            .font(.caption.monospaced())
                            .multilineTextAlignment(.trailing)
                            .textSelection(.enabled)
                    }
                }
            }

            Section {
                SecureField(keyPlaceholder, text: $apiKey)
                    .textContentType(.password)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onChange(of: apiKey) { keyChanged = true }
                ForEach(connection.wrappedValue.extraHeaders.keys.sorted(), id: \.self) { name in
                    LabeledContent(name, value: connection.wrappedValue.extraHeaders[name] ?? "")
                        .swipeActions {
                            Button("Delete", role: .destructive) { draft?.extraHeaders[name] = nil }
                        }
                }
                HStack {
                    TextField("Header", text: $headerName)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("Value", text: $headerValue)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("Add") {
                        draft?.extraHeaders[headerName] = headerValue
                        headerName = ""
                        headerValue = ""
                    }
                    .disabled(headerName.isEmpty)
                }
            } header: {
                Text("Authentication")
            } footer: {
                Text("The key is stored in the Keychain on this device. Local servers usually don't need one.")
            }

            Section {
                Picker("Images", selection: connection.supportsImages) {
                    Text("Automatic").tag(Bool?.none)
                    Text("Supported").tag(Bool?.some(true))
                    Text("Not Supported").tag(Bool?.some(false))
                }
                Picker("Tools", selection: connection.supportsTools) {
                    Text("Automatic").tag(Bool?.none)
                    Text("Supported").tag(Bool?.some(true))
                    Text("Not Supported").tag(Bool?.some(false))
                }
            } header: {
                Text("Models")
            } footer: {
                Text("Automatic uses what the server's model list says, and allows images and tools when it doesn't say.")
            }

            Section {
                NavigationLink("Sampling and System Prompt") {
                    Form {
                        SettingsLevelSections(
                            sampling: connection.wrappedValue.sampling,
                            thinking: nil,
                            systemPrompt: connection.wrappedValue.systemPrompt,
                            extraJSON: connection.wrappedValue.extraBodyJSON,
                            effective: nil,
                            onSampling: { key, value in draft?.sampling[key] = value },
                            onSystemPrompt: { draft?.systemPrompt = $0 },
                            onExtraJSON: { draft?.extraBodyJSON = $0 }
                        )
                    }
                    .navigationTitle("Server Defaults")
                }
                LabeledContent("Request Timeout") {
                    Stepper("\(Int(connection.wrappedValue.requestTimeout / 60)) min", value: Binding(
                        get: { connection.wrappedValue.requestTimeout / 60 },
                        set: { draft?.requestTimeout = $0 * 60 }
                    ), in: 1...60)
                }
            } footer: {
                Text("Server settings apply to every model on this server. Each model and chat can override them; thinking is set per model.")
            }

            Section("Diagnostics") {
                NavigationLink {
                    ConnectionTestView(connection: currentDraft, apiKey: currentKey)
                } label: {
                    LabeledContent("Test Connection") {
                        if let last = connection.wrappedValue.lastTest {
                            Label(last.passed ? "Passed" : "Failed", systemImage: last.passed ? "checkmark.circle.fill" : "xmark.circle.fill")
                                .foregroundStyle(last.passed ? .green : .red)
                                .labelStyle(.titleAndIcon)
                        }
                    }
                }
                NavigationLink("curl Commands") {
                    CurlView(connection: currentDraft, apiKey: currentKey)
                }
            }
        }
    }

    /// Where chat requests go with the typed URL.
    private var chatRequestURL: String? {
        guard var preview = draft, let base = URLBuilder.normalize(urlText)?.base else { return nil }
        preview.baseURL = base
        return preview.apiURL(preview.apiStyle == .anthropicMessages ? "/messages" : "/chat/completions").absoluteString
    }

    private var keyPlaceholder: String {
        if draft?.apiKeyRef != nil, !keyChanged { return "Saved (enter a new key to replace it)" }
        return draft?.requiresAPIKey == true ? "API key (required)" : "API key (optional)"
    }

    /// The draft with the typed URL applied (for Test and curl).
    private var currentDraft: ServerConnection {
        var connection = draft ?? ServerConnection.openAICompatible(baseURL: URL(string: "http://localhost")!)
        if let normalized = URLBuilder.normalize(urlText, defaultPrefix: connection.apiPrefix) {
            connection.baseURL = normalized.base
        }
        return connection
    }

    private var currentKey: String? {
        if keyChanged { return apiKey.isEmpty ? nil : apiKey }
        return draft.flatMap { app.apiKey(for: $0) }
    }

    private func loadDraft() {
        guard draft == nil, let connection = app.connection(connectionID) else { return }
        draft = connection
        urlText = connection.baseURL.absoluteString
    }

    private func save() {
        guard var updated = draft else { return }
        if !updated.isOnDevice, let normalized = URLBuilder.normalize(urlText, defaultPrefix: updated.apiPrefix) {
            updated.baseURL = normalized.base
        }
        let key: String? = keyChanged ? apiKey : nil
        Task {
            await app.saveConnection(updated, apiKey: key)
            Haptics.success()
            dismiss()
        }
    }
}

/// Runs the connection test and shows each step.
struct ConnectionTestView: View {
    let connection: ServerConnection
    let apiKey: String?

    @Environment(AppModel.self) private var app
    @State private var steps: [ConnectionTestStep] = []
    @State private var isRunning = false
    @State private var testVision = false
    @State private var testTools = false
    @State private var modelID: String?
    @State private var models: [String] = []

    var body: some View {
        Form {
            Section {
                Picker("Model", selection: $modelID) {
                    Text("First listed").tag(String?.none)
                    ForEach(models, id: \.self) { Text(ModelNameFormatter.shortName($0)).tag(String?.some($0)) }
                }
                Toggle("Send a Test Image", isOn: $testVision)
                Toggle("Test Tool Calling", isOn: $testTools)
                Button {
                    run()
                } label: {
                    HStack {
                        Text(isRunning ? "Testing…" : "Run Test")
                        if isRunning { Spacer(); ProgressView() }
                    }
                }
                .disabled(isRunning)
            }

            if !steps.isEmpty {
                Section("Results") {
                    ForEach(steps) { step in
                        NavigationLink {
                            TestStepDetail(step: step)
                        } label: {
                            TestStepRow(step: step)
                        }
                        .disabled(step.request == nil && step.response == nil && step.hint == nil)
                    }
                }
            }
        }
        .navigationTitle("Test Connection")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            models = ((try? await ProviderFactory.make(connection: connection, apiKey: apiKey).listModels()) ?? []).map(\.id)
            models = ModelNameFormatter.sortedByShortName(models)
        }
    }

    private func run() {
        isRunning = true
        steps = []
        let tester = ConnectionTester(connection: connection, apiKey: apiKey)
        let options = ConnectionTester.Options(modelID: modelID, testVision: testVision, testToolCalling: testTools)
        Task {
            for await update in tester.run(options) {
                steps = update
            }
            isRunning = false
            let summary = ConnectionTester.summary(of: steps)
            summary.passed ? Haptics.success() : Haptics.error()
            if var saved = app.connection(connection.id) {
                saved.lastTest = summary
                await app.saveConnection(saved)
            }
        }
    }
}

private struct TestStepRow: View {
    let step: ConnectionTestStep

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            icon
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(step.title)
                    Spacer()
                    if let ms = step.durationMs {
                        Text(MetricsFormatter.duration(ms: ms))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                if !step.detail.isEmpty {
                    Text(step.detail).font(.footnote).foregroundStyle(.secondary)
                }
                if let hint = step.hint {
                    Text(hint).font(.footnote).foregroundStyle(.orange)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var icon: some View {
        switch step.status {
        case .pending: Image(systemName: "circle").foregroundStyle(.tertiary)
        case .running: ProgressView()
        case .passed: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .warning: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        case .failed: Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
        case .skipped: Image(systemName: "minus.circle").foregroundStyle(.tertiary)
        }
    }
}

private struct TestStepDetail: View {
    let step: ConnectionTestStep

    var body: some View {
        List {
            Section { TestStepRow(step: step) }
            if let request = step.request {
                Section("Request") {
                    Text(request).font(.caption.monospaced()).textSelection(.enabled)
                }
            }
            if let response = step.response {
                Section("Response") {
                    Text(response).font(.caption.monospaced()).textSelection(.enabled)
                }
            }
        }
        .navigationTitle(step.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// curl commands for the requests the app sends to this server.
struct CurlView: View {
    let connection: ServerConnection
    let apiKey: String?

    @Environment(AppModel.self) private var app
    @State private var revealKey = false
    @State private var copiedID: String?

    var body: some View {
        List {
            Section {
                Toggle("Show API Key", isOn: $revealKey)
                    .disabled(apiKey == nil)
            } footer: {
                Text("With the key hidden, commands use \(CurlRenderer.keyPlaceholder). Set it in your shell first.")
            }
            ForEach(examples) { example in
                Section {
                    Text(example.command)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                    HStack {
                        Button {
                            UIPasteboard.general.string = example.command
                            copiedID = example.id
                            Haptics.success()
                        } label: {
                            Label(copiedID == example.id ? "Copied" : "Copy", systemImage: copiedID == example.id ? "checkmark" : "doc.on.doc")
                        }
                        Spacer()
                        ShareLink(item: example.command) {
                            Label("Share", systemImage: "square.and.arrow.up")
                        }
                    }
                    .buttonStyle(.borderless)
                } header: {
                    Text(example.title)
                } footer: {
                    if let note = example.note { Text(note) }
                }
            }
        }
        .navigationTitle("curl")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var examples: [CurlExample] {
        let workspace = app.listedWorkspaces(for: connection.id).first
        let settings = (try? SettingsResolver(connection: connection, thinkingTemplate: workspace?.thinkingTemplate).resolve())
            ?? EffectiveSettings(thinkingTemplate: workspace?.thinkingTemplate)
        let modelID = workspace?.modelID
        return CurlRenderer.examples(connection: connection, apiKey: apiKey, model: modelID, settings: settings, revealKey: revealKey)
    }
}
