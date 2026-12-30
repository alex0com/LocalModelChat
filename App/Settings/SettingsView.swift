import GueeeCore
import SwiftUI

/// App settings, presented as a sheet with its own navigation stack.
struct SettingsView: View {
    let navigator: Navigator
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var store = app.settingsStore
        NavigationStack {
            Form {
                Section("Servers") {
                    ForEach(app.connections) { connection in
                        NavigationLink {
                            ServerEditorView(connectionID: connection.id)
                        } label: {
                            HStack {
                                StatusDot(status: app.serverState(connection.id).status)
                                VStack(alignment: .leading) {
                                    Text(connection.name)
                                    Text("\(connection.kindLabel) · \(connection.hostDescription)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    Button("Add Server…", systemImage: "plus") {
                        navigator.sheet = .addServer
                    }
                }

                Section {
                    NavigationLink { GeneralSettings() } label: { Label("General", systemImage: "gearshape") }
                    NavigationLink { TextSettings() } label: { Label("Text", systemImage: "textformat.size") }
                    NavigationLink { ChatSettings() } label: { Label("Chat", systemImage: "bubble.left.and.text.bubble.right") }
                    NavigationLink { ToolsSettings() } label: { Label("Tools & MCP", systemImage: "wrench.and.screwdriver") }
                    NavigationLink { AdvancedSettings() } label: { Label("Advanced", systemImage: "slider.horizontal.3") }
                }

                Section {
                    NavigationLink { HelpView() } label: { Label("Help", systemImage: "questionmark.circle") }
                    NavigationLink { AboutView() } label: { Label("About Local Model Chat", systemImage: "info.circle") }
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .onChange(of: store.revision) { app.settingsChanged() }
        }
    }
}

private struct GeneralSettings: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var store = app.settingsStore
        Form {
            Section {
                Picker("Appearance", selection: $store.settings.colorScheme) {
                    Text("System").tag(ColorSchemePreference.system)
                    Text("Light").tag(ColorSchemePreference.light)
                    Text("Dark").tag(ColorSchemePreference.dark)
                }
                .pickerStyle(.segmented)
            }
            Section {
                Picker("Chat Titles", selection: $store.settings.titleMode) {
                    Text("First Line of the First Message").tag(TitleMode.firstLine)
                    Text("Written by the Model").tag(TitleMode.llm)
                }
            } footer: {
                Text("Titles written by the model cost one short extra request per chat.")
            }
            Section {
                Toggle("Ask Before Deleting Chats", isOn: $store.settings.confirmDelete)
                Stepper("Keep Deleted Chats \(store.settings.keepDeletedDays) Days", value: $store.settings.keepDeletedDays, in: 1...365)
            } header: {
                Text("Deleting")
            }
            Section {
                Toggle("Haptics", isOn: $store.settings.haptics)
            }
        }
        .navigationTitle("General")
    }
}

private struct TextSettings: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var store = app.settingsStore
        Form {
            Section {
                LabeledContent("Text Size") {
                    Stepper("\(Int((store.settings.textScale * 100).rounded())) %", value: $store.settings.textScale, in: 0.7...2.0, step: 0.1)
                }
                LabeledContent("Line Spacing") {
                    Stepper(String(format: "%.2f", store.settings.lineSpacing), value: $store.settings.lineSpacing, in: 1.0...2.0, step: 0.05)
                }
            } footer: {
                Text("Chat text follows your Dynamic Type size (Settings → Display & Brightness → Text Size). These settings scale it further.")
            }
            Section("Fonts") {
                ForEach(TextRole.allCases) { role in
                    NavigationLink {
                        FontRoleEditor(role: role)
                    } label: {
                        LabeledContent(role.label) {
                            Text("Sample")
                                .font(store.font(for: role))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            Section {
                Button("Reset Text Settings") {
                    store.settings.fonts = Dictionary(uniqueKeysWithValues: TextRole.allCases.map { ($0, $0.defaultFont) })
                    store.settings.textScale = 1
                    store.settings.lineSpacing = 1.25
                }
            }
        }
        .navigationTitle("Text")
    }
}

private struct FontRoleEditor: View {
    let role: TextRole
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var store = app.settingsStore
        let spec = Binding<FontSpec>(
            get: { store.settings.fonts[role] ?? role.defaultFont },
            set: { store.settings.fonts[role] = $0 }
        )
        Form {
            Section {
                Picker("Font", selection: spec.family) {
                    ForEach(SettingsStore.familyChoices, id: \.label) { choice in
                        Text(choice.label).tag(choice.value)
                    }
                }
                Stepper("Size \(spec.wrappedValue.size, specifier: "%.1f") pt", value: spec.size, in: 9...32, step: 0.5)
            } footer: {
                Text("Sizes are at the default Dynamic Type size; larger text settings scale them up.")
            }
            Section("Preview") {
                Text("The quick brown fox jumps over the lazy dog. 0123456789")
                    .font(store.font(for: role))
            }
        }
        .navigationTitle(role.label)
    }
}

private struct ChatSettings: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var store = app.settingsStore
        Form {
            Section {
                NavigationLink {
                    StarterPromptsSettings()
                } label: {
                    LabeledContent("Starter Prompts", value: "\(store.settings.starterPrompts.filter(\.isEnabled).count)")
                }
            } footer: {
                Text("Suggestions shown in a new, empty chat.")
            }
            Section {
                Picker("Return Key", selection: $store.settings.sendKey) {
                    Text("Sends (⇧↩ for a new line)").tag(SendKey.enter)
                    Text("New Line (⌘↩ sends)").tag(SendKey.commandEnter)
                }
            } header: {
                Text("Hardware Keyboard")
            } footer: {
                Text("On the on-screen keyboard, Return always starts a new line; tap the send button to send.")
            }
            Section("Thinking") {
                Picker("Thinking Blocks", selection: $store.settings.thinkingDisplay) {
                    Text("Collapse When Done").tag(ThinkingDisplay.collapseWhenDone)
                    Text("Always Expanded").tag(ThinkingDisplay.alwaysExpanded)
                    Text("Always Collapsed").tag(ThinkingDisplay.alwaysCollapsed)
                }
                Toggle("Render Thinking as Markdown", isOn: $store.settings.renderThinkingAsMarkdown)
            }
            Section("Messages") {
                Toggle("Render Your Messages as Markdown", isOn: $store.settings.renderUserMessagesAsMarkdown)
                Toggle("Render Math", isOn: $store.settings.renderMath)
                Toggle("Show Speed and Token Counts", isOn: $store.settings.showMessageStats)
                Toggle("Show Statistics per Tool Turn", isOn: $store.settings.showAgenticTurnStats)
                Toggle("Expand Tool Calls", isOn: $store.settings.alwaysExpandToolCalls)
                Toggle("Show Code Blocks at Full Height", isOn: $store.settings.fullHeightCodeBlocks)
                Toggle("Scroll Along While Generating", isOn: Binding(get: { !store.settings.disableAutoScroll }, set: { store.settings.disableAutoScroll = !$0 }))
            }
            Section {
                Stepper("Paste as File Over \(store.settings.pasteLongTextToFileLength) Characters", value: $store.settings.pasteLongTextToFileLength, in: 500...50_000, step: 500)
                Stepper("Images Up to \(store.settings.maxImageMegapixels, specifier: "%.0f") MP", value: $store.settings.maxImageMegapixels, in: 1...24, step: 1)
                Toggle("Send PDF Pages as Images", isOn: $store.settings.pdfAsImages)
            } header: {
                Text("Attachments")
            } footer: {
                Text("Images are scaled down before sending. PDF pages as images help vision models read layouts and charts.")
            }
        }
        .navigationTitle("Chat")
    }
}

/// Add, edit, reorder, turn off and delete the prompts an empty chat suggests.
/// Edits stay local until a prompt is toggled, deleted or moved, Return is pressed, or the screen
/// closes, so typing doesn't rebuild every open transcript on each keystroke.
private struct StarterPromptsSettings: View {
    @Environment(AppModel.self) private var app
    @State private var prompts: [StarterPrompt] = []
    @State private var loaded = false
    @FocusState private var focused: UUID?

    var body: some View {
        Form {
            Section {
                ForEach($prompts) { $prompt in
                    HStack {
                        TextField("Prompt", text: $prompt.text)
                            .focused($focused, equals: prompt.id)
                            .foregroundStyle(prompt.isEnabled ? .primary : .secondary)
                            .submitLabel(.done)
                            .onSubmit(commit)
                        Toggle("Show", isOn: Binding(
                            get: { prompt.isEnabled },
                            set: { prompt.isEnabled = $0; commit() }
                        ))
                        .labelsHidden()
                    }
                }
                .onDelete { prompts.remove(atOffsets: $0); commit() }
                .onMove { prompts.move(fromOffsets: $0, toOffset: $1); commit() }
                Button("Add Prompt", systemImage: "plus") {
                    let prompt = StarterPrompt(text: "")
                    prompts.append(prompt)
                    focused = prompt.id
                }
            } footer: {
                Text("Tap a prompt in a new chat to put it in the message field. Turn a prompt off to hide it without deleting it.")
            }
            Section {
                Button("Restore Default") {
                    prompts = StarterPrompt.defaults
                    commit()
                }
            }
        }
        .navigationTitle("Starter Prompts")
        .toolbar { EditButton() }
        .onAppear {
            guard !loaded else { return }
            prompts = app.settingsStore.settings.starterPrompts
            loaded = true
        }
        .onDisappear {
            prompts.removeAll { $0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            commit()
        }
    }

    private func commit() {
        app.settingsStore.settings.starterPrompts = prompts
    }
}

private struct ToolsSettings: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var store = app.settingsStore
        Form {
            Section {
                NavigationLink {
                    MCPServersView()
                } label: {
                    LabeledContent("MCP Servers", value: "\(app.mcpServers.count)")
                }
            } footer: {
                Text("MCP servers give models tools, prompts and resources. iPhone and iPad connect to servers over HTTP.")
            }
            Section("Agent") {
                Stepper("Up to \(store.settings.maxAgenticTurns) Tool Turns", value: $store.settings.maxAgenticTurns, in: 1...500, step: 5)
                Stepper("Tool Timeout \(Int(store.settings.mcpRequestTimeoutSeconds)) s", value: $store.settings.mcpRequestTimeoutSeconds, in: 10...1800, step: 10)
                Stepper("Connect Timeout \(Int(store.settings.mcpHandshakeTimeoutSeconds)) s", value: $store.settings.mcpHandshakeTimeoutSeconds, in: 3...120, step: 1)
                Stepper("Keep Tool Log \(store.settings.toolLogRetentionDays) Days", value: $store.settings.toolLogRetentionDays, in: 1...365)
            }
        }
        .navigationTitle("Tools & MCP")
        .onChange(of: store.settings.mcpHandshakeTimeoutSeconds) { _, seconds in
            Task { await app.mcpHost.setHandshakeTimeout(seconds) }
        }
    }
}

private struct AdvancedSettings: View {
    @Environment(AppModel.self) private var app
    @State private var confirmReset = false

    var body: some View {
        @Bindable var store = app.settingsStore
        Form {
            Section {
                Toggle("Show Raw Output Option", isOn: $store.settings.showRawOutputToggle)
                Toggle("Don't Separate Thinking", isOn: $store.settings.disableReasoningParsing)
            } footer: {
                Text("Earlier thinking is sent back with each request, and the model's chat template decides whether to use it.")
            }
            Section {
                Button("Reset All Settings", role: .destructive) { confirmReset = true }
            }
        }
        .navigationTitle("Advanced")
        .confirmationDialog("Reset all settings?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Reset", role: .destructive) { store.resetToDefaults() }
        } message: {
            Text("Servers, models and chats are kept.")
        }
    }
}

private struct AboutView: View {
    var body: some View {
        List {
            Section {
                LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
                LabeledContent("Build", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "")
            }
            Section {
                Text("Local Model Chat chats with AI models on this device (open-weight MLX models from Hugging Face, or Apple's on-device model) and on servers you run or choose. It has no accounts and no analytics: chats with models on the device stay on it, and messages to server models go only to the servers you add.")
                    .font(.callout)
            }
            Section("Open Source") {
                ForEach(Self.packages, id: \.0) { name, license in
                    LabeledContent(name, value: license)
                }
            }
            Section {
                Text("Local Model Chat is released under the MIT License.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("About")
    }

    static let packages: [(String, String)] = [
        ("MLX Swift", "MIT"),
        ("MLX Swift LM", "MIT"),
        ("swift-transformers", "Apache 2.0"),
        ("swift-huggingface", "Apache 2.0"),
        ("swift-jinja", "Apache 2.0"),
        ("yyjson", "MIT"),
        ("GRDB.swift", "MIT"),
        ("swift-markdown", "Apache 2.0"),
        ("swift-cmark", "BSD 2-Clause"),
        ("MCP Swift SDK", "MIT / Apache 2.0"),
        ("SwiftMath", "MIT"),
        ("EventSource", "MIT"),
        ("swift-log", "Apache 2.0"),
        ("swift-nio", "Apache 2.0"),
        ("swift-crypto", "Apache 2.0"),
        ("swift-asn1", "Apache 2.0"),
        ("swift-collections", "Apache 2.0"),
        ("swift-numerics", "Apache 2.0"),
        ("swift-atomics", "Apache 2.0"),
        ("swift-system", "Apache 2.0"),
    ]
}
