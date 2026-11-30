import GueeeCore
import GueeeMCP
import SwiftUI

/// Settings for this chat or this model: model status, sampling with sources, thinking, system
/// prompt, tools, context and stats. A trailing column on iPad, a sheet on iPhone.
struct InspectorView: View {
    let workspace: WorkspaceModel
    let controller: ChatController
    let navigator: Navigator

    @Environment(AppModel.self) private var app
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var scope: Scope = .chat

    enum Scope: Hashable {
        case chat, model
    }

    var body: some View {
        NavigationStack {
            Form {
                modelSection

                Section {
                    Picker("Applies To", selection: $scope) {
                        Text("This Chat").tag(Scope.chat)
                        Text("This Model").tag(Scope.model)
                    }
                    .pickerStyle(.segmented)
                } footer: {
                    Text(scope == .chat
                         ? "Changes apply to this chat only."
                         : "Changes apply to every chat with \(workspace.displayName) on \(workspace.connection.name).")
                }

                SettingsLevelSections(
                    sampling: overrides.sampling,
                    thinking: overrides.thinking,
                    systemPrompt: overrides.systemPrompt,
                    extraJSON: overrides.extraBodyJSON,
                    effective: effective,
                    engine: workspace.connection.engine,
                    onSampling: { key, value in update { $0.sampling[key] = value } },
                    onThinking: { level in update { $0.thinking = level } },
                    onSystemPrompt: { text in update { $0.systemPrompt = text } },
                    onExtraJSON: { text in update { $0.extraBodyJSON = text } }
                )

                toolsSection
                contextSection

                Section {
                    Button("Continue with Another Model…", systemImage: "arrow.triangle.branch") {
                        navigator.isInspectorPresented = false
                        navigator.sheet = .continueWithModel(conversationID: controller.id, workspaceID: workspace.workspace.id)
                    }
                    ShareLink(item: controller.markdownExport, subject: Text(controller.conversation.title)) {
                        Label("Share Chat as Markdown", systemImage: "square.and.arrow.up")
                    }
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if sizeClass == .compact {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { navigator.isInspectorPresented = false }
                    }
                }
            }
        }
    }

    // MARK: Values for the chosen scope

    private var overrides: SettingsOverrides {
        _ = controller.settingsRevision
        return scope == .chat ? controller.conversation.overrides : workspace.workspace.overrides
    }

    private var effective: EffectiveSettings? {
        _ = controller.settingsRevision
        return try? workspace.effectiveSettings(for: controller.conversation)
    }

    private func update(_ change: (inout SettingsOverrides) -> Void) {
        switch scope {
        case .chat:
            var conversation = controller.conversation
            change(&conversation.overrides)
            workspace.save(conversation)
        case .model:
            workspace.updateWorkspace { change(&$0.overrides) }
        }
        Haptics.tap()
    }

    // MARK: Model

    private var modelSection: some View {
        Section {
            LabeledContent("Model") {
                Text(workspace.workspace.modelID)
                    .font(.callout)
                    .multilineTextAlignment(.trailing)
                    .textSelection(.enabled)
            }
            LabeledContent("Server") {
                HStack(spacing: 6) {
                    StatusDot(status: workspace.status)
                    Text("\(workspace.connection.name) · \(workspace.status.label)")
                }
            }
            HStack(spacing: 8) {
                Badge(text: workspace.supportsVision ? "Vision" : "No Vision", symbol: workspace.supportsVision ? "eye" : "eye.slash")
                Badge(text: workspace.supportsTools ? "Tools" : "No Tools", symbol: "wrench.and.screwdriver")
                if let context = workspace.contextLength {
                    Badge(text: MetricsFormatter.compactTokens(context), symbol: "text.alignleft")
                }
            }
            if workspace.capabilities.isRouter, workspace.modelLoadState != .loaded {
                Button("Load Model on Server", systemImage: "bolt") { workspace.loadModel() }
            }
            LabeledContent("Profile", value: workspace.profile.displayName)
            NavigationLink("Server Settings") {
                ServerEditorView(connectionID: workspace.connection.id)
            }
            Button("Check Server", systemImage: "arrow.clockwise") {
                Task { await workspace.refreshStatus() }
            }
        }
    }

    // MARK: Tools

    private var selection: ToolSelection {
        _ = controller.settingsRevision
        return scope == .chat ? workspace.toolSelection(for: controller.conversation) : workspace.workspace.tools
    }

    private func updateTools(_ change: (inout ToolSelection) -> Void) {
        switch scope {
        case .chat:
            var conversation = controller.conversation
            var tools = conversation.tools ?? workspace.workspace.tools
            change(&tools)
            conversation.tools = tools
            workspace.save(conversation)
        case .model:
            workspace.updateWorkspace { change(&$0.tools) }
        }
        Task { await workspace.refreshAvailableTools() }
    }

    @ViewBuilder
    private var toolsSection: some View {
        Section {
            if !workspace.supportsTools {
                Text("This model's profile says it doesn't call tools. Change it in the server's settings if it does.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if workspace.capabilities.serverToolsAvailable {
                Toggle(isOn: Binding(get: { selection.serverToolsEnabled }, set: { value in updateTools { $0.serverToolsEnabled = value } })) {
                    Label("Server Tools", systemImage: "server.rack")
                }
            }
            ForEach(app.mcpServers.filter(\.isEnabled)) { server in
                Toggle(isOn: Binding(
                    get: { selection.mcpServerIDs.contains(server.id) },
                    set: { on in updateTools { tools in if on { tools.mcpServerIDs.insert(server.id) } else { tools.mcpServerIDs.remove(server.id) } } }
                )) {
                    HStack {
                        Text(server.name)
                        if let state = app.mcpStates[server.id], state.isConnected {
                            Text("\(state.tools.count)").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            if !workspace.availableTools.isEmpty {
                NavigationLink("Individual Tools") {
                    Form {
                        ForEach(workspace.availableTools) { tool in
                            Toggle(isOn: Binding(
                                get: { !selection.disabledToolKeys.contains(tool.key) },
                                set: { on in updateTools { tools in if on { tools.disabledToolKeys.remove(tool.key) } else { tools.disabledToolKeys.insert(tool.key) } } }
                            )) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(tool.title ?? tool.originalName)
                                    Text(tool.sourceLabel).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    .navigationTitle("Tools")
                }
            }
            if !workspace.grants.isEmpty {
                NavigationLink("Permissions (\(workspace.grants.count))") {
                    Form {
                        Section {
                            ForEach(workspace.grants) { grant in
                                LabeledContent(grant.label, value: grant.scope == .tool ? "Tool" : "Server")
                                    .swipeActions {
                                        Button("Revoke", role: .destructive) { workspace.revokeGrant(grant) }
                                    }
                            }
                        } footer: {
                            Text("Swipe to revoke. Without a permission, the app asks before each call.")
                        }
                    }
                    .navigationTitle("Permissions")
                }
            }
            if app.mcpServers.isEmpty && !workspace.capabilities.serverToolsAvailable {
                Text("Add MCP servers in Settings → Tools & MCP.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("Tools")
        }
    }

    // MARK: Context and stats

    @ViewBuilder
    private var contextSection: some View {
        let usage = controller.contextUsage
        let averages = controller.averages
        Section("Context") {
            if let fraction = usage.fraction, let total = usage.total {
                Gauge(value: min(1, fraction)) {
                    Text("\(MetricsFormatter.tokens(usage.used)) of \(MetricsFormatter.tokens(total)) tokens")
                }
                .tint(fraction > 0.9 ? .orange : .accentColor)
            } else {
                LabeledContent("Used", value: "\(MetricsFormatter.tokens(usage.used)) tokens")
            }
            if let generation = averages.generation {
                LabeledContent("Average Generation", value: MetricsFormatter.speed(generation))
            }
            if let prompt = averages.prompt {
                LabeledContent("Average Prompt Reading", value: MetricsFormatter.speed(prompt))
            }
            if averages.tokens > 0 {
                LabeledContent("Generated", value: "\(MetricsFormatter.tokens(averages.tokens)) tokens")
            }
        }
    }
}
