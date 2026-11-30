import GueeeCore
import GueeeMCP
import Observation
import SwiftUI

/// One workspace: a model on a server, with its chats, settings, tools and tool permissions.
///
/// The model never changes. Opening another model opens that model's own workspace.
@MainActor
@Observable
final class WorkspaceModel {
    let app: AppModel
    private(set) var workspace: Workspace
    private(set) var connection: ServerConnection
    private(set) var status: ServerStatus = .unknown
    private(set) var capabilities = ServerCapabilities()
    private(set) var conversations: [Conversation] = []
    private(set) var grants: [ToolGrant] = []
    private(set) var availableTools: [ToolDefinition] = []
    private(set) var hasLoadedConversations = false

    /// Tool calls waiting for Allow/Deny, by call ID.
    private(set) var pendingPermissions: [String: ToolPermissionRequest] = [:]
    @ObservationIgnored private var permissionContinuations: [String: CheckedContinuation<PermissionDecision, Never>] = [:]
    /// The agentic loop reached its turn limit and asks whether to continue.
    private(set) var pendingContinue: (conversationID: UUID, turns: Int)?
    @ObservationIgnored private var continueContinuation: CheckedContinuation<Bool, Never>?

    @ObservationIgnored private(set) var controllers: [UUID: ChatController] = [:]
    @ObservationIgnored private(set) var engine: ChatEngine!
    @ObservationIgnored private var llamaTools: LlamaServerToolSource?
    @ObservationIgnored private var engineRebuildPending = false
    @ObservationIgnored private var statusTask: Task<Void, Never>?
    @ObservationIgnored private var saveTask: Task<Void, Never>?

    init(app: AppModel, workspace: Workspace, connection: ServerConnection) {
        self.app = app
        self.workspace = workspace
        self.connection = connection
        rebuildEngine()
    }

    // MARK: Lifecycle

    func start() {
        Task { await reloadConversations() }
        Task { await reloadGrants() }
        Task { await refreshAvailableTools() }
        startStatusPolling()
        markOpened()
    }

    func stop() {
        statusTask?.cancel()
        statusTask = nil
        Task { await engine.cancelAll() }
    }

    func markOpened() {
        workspace.lastOpenedAt = Date()
        persistWorkspaceSoon()
    }

    private func rebuildEngine() {
        let llama: LlamaServerToolSource? = connection.engine == .llamaCpp
            ? LlamaServerToolSource(client: LlamaCppClient(connection: connection, apiKey: app.apiKey(for: connection)))
            : nil
        llamaTools = llama
        var providers: [any ToolProviding] = [app.mcpHost]
        if let llama { providers.append(llama) }
        engine = ChatEngine(store: app.database, toolRouter: ToolRouter(providers: providers), delegate: self)
    }

    /// The server was edited (same ID, new values).
    func connectionChanged(_ updated: ServerConnection) {
        connection = updated
        if controllers.values.allSatisfy({ !$0.isGenerating }) {
            rebuildEngine()
        } else {
            engineRebuildPending = true
        }
        Task { await refreshStatus() }
    }

    /// Another part of the app saved this workspace (for example the Models list re-listed it).
    func workspaceChangedElsewhere(_ updated: Workspace) {
        workspace.isListed = updated.isListed
        workspace.sortIndex = updated.sortIndex
    }

    func settingsChanged() {
        for controller in controllers.values { controller.rebuildTranscript() }
    }

    // MARK: Derived

    var displayName: String { workspace.displayName }

    var profile: ModelProfile {
        app.profiles.resolve(modelID: workspace.modelID, explicitID: connection.profileID)
    }

    var supportsVision: Bool {
        connection.supportsImages ?? capabilities.model(id: workspace.modelID)?.supportsVision ?? capabilities.vision ?? profile.vision ?? false
    }

    var supportsTools: Bool {
        connection.supportsTools ?? profile.tools ?? true
    }

    var apiKey: String? { app.apiKey(for: connection) }

    var contextLength: Int? { capabilities.contextLength(for: workspace.modelID) }

    var canStopReasoning: Bool { connection.engine == .llamaCpp && connection.apiStyle == .openAIChat }

    /// The server is reachable but doesn't list this model (any more).
    var isModelMissing: Bool {
        capabilities.reachable && !capabilities.models.isEmpty && capabilities.model(id: workspace.modelID) == nil
    }

    var modelLoadState: ModelLoadState? { capabilities.model(id: workspace.modelID)?.loadState }

    func effectiveSettings(for conversation: Conversation?) throws -> EffectiveSettings {
        try SettingsResolver(
            connection: connection,
            workspace: workspace.overrides,
            chat: conversation?.overrides ?? SettingsOverrides(),
            profile: profile,
            serverDefaults: capabilities.defaultSampling
        ).resolve()
    }

    func toolSelection(for conversation: Conversation?) -> ToolSelection {
        conversation?.tools ?? workspace.tools
    }

    func tools(for conversation: Conversation?) async -> [ToolDefinition] {
        guard supportsTools else { return [] }
        let selection = toolSelection(for: conversation)
        guard !selection.isEmpty else { return [] }
        var all: [ToolDefinition] = []
        if !selection.mcpServerIDs.isEmpty {
            await app.mcpHost.ensureConnected(selection.mcpServerIDs)
            all += await app.mcpHost.tools(for: selection)
        }
        if let llamaTools, selection.serverToolsEnabled {
            all += await llamaTools.tools(for: selection)
        }
        all = all.filter { !selection.disabledToolKeys.contains($0.key) }
        return ToolDefinition.assignWireNames(all)
    }

    /// Refreshes the tool list shown in Settings for this model.
    func refreshAvailableTools() async {
        var selection = workspace.tools
        selection.disabledToolKeys = []
        var all: [ToolDefinition] = []
        if !selection.mcpServerIDs.isEmpty { all += await app.mcpHost.tools(for: selection) }
        if let llamaTools, capabilities.serverToolsAvailable {
            var serverSelection = selection
            serverSelection.serverToolsEnabled = true
            all += await llamaTools.tools(for: serverSelection)
        }
        availableTools = all
    }

    // MARK: Server status

    private func startStatusPolling() {
        statusTask?.cancel()
        statusTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.refreshStatus()
                let interval: Double = self.status.isOnline ? 30 : 8
                try? await Task.sleep(for: .seconds(interval))
            }
        }
    }

    func refreshStatus() async {
        if engineRebuildPending, controllers.values.allSatisfy({ !$0.isGenerating }) {
            engineRebuildPending = false
            rebuildEngine()
        }
        let result = await ServerProbe(connection: connection, apiKey: apiKey).probe(modelID: workspace.modelID)
        status = result.status
        if result.capabilities.reachable {
            capabilities = result.capabilities
        }
    }

    /// llama.cpp routers: load this workspace's model.
    func loadModel() {
        guard capabilities.isRouter else { return }
        status = .loadingModel
        Task {
            do {
                try await LlamaCppClient(connection: connection, apiKey: apiKey).loadModel(workspace.modelID)
            } catch {
                app.showError("Couldn't load \(displayName): \(error.localizedDescription)")
            }
            await refreshStatus()
        }
    }

    // MARK: Conversations

    func reloadConversations() async {
        conversations = (try? await app.database.conversations(workspaceID: workspace.id)) ?? []
        hasLoadedConversations = true
    }

    func conversation(_ id: UUID) -> Conversation? {
        conversations.first { $0.id == id }
    }

    /// Returns an empty chat to type into, reusing an existing empty one.
    func newConversation() -> Conversation {
        if let empty = conversations.first(where: { $0.currentLeafID == nil && $0.title == Conversation.untitled }) {
            return empty
        }
        let conversation = Conversation(workspaceID: workspace.id)
        conversations.insert(conversation, at: 0)
        Task {
            try? await app.database.save(conversation)
            await app.reloadCounts()
        }
        return conversation
    }

    func update(_ conversation: Conversation) {
        if let index = conversations.firstIndex(where: { $0.id == conversation.id }) {
            conversations[index] = conversation
        } else if !conversation.isDeleted {
            conversations.insert(conversation, at: 0)
        }
        conversations.sort { $0.updatedAt > $1.updatedAt }
    }

    func save(_ conversation: Conversation) {
        update(conversation)
        controllers[conversation.id]?.conversationChanged(conversation)
        Task { try? await app.database.save(conversation) }
    }

    func rename(_ id: UUID, to title: String) {
        guard var conversation = conversation(id) else { return }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        conversation.title = trimmed.isEmpty ? Conversation.untitled : trimmed
        save(conversation)
    }

    func togglePin(_ id: UUID) {
        guard var conversation = conversation(id) else { return }
        conversation.isPinned.toggle()
        save(conversation)
        Haptics.tap()
    }

    /// Moves chats to Recently Deleted, with an Undo toast.
    func delete(_ ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        for id in ids {
            if let controller = controllers[id], controller.isGenerating { controller.stop() }
        }
        let now = Date()
        let removed = conversations.filter { ids.contains($0.id) }.map { conversation -> Conversation in
            var copy = conversation
            copy.deletedAt = now
            return copy
        }
        conversations.removeAll { ids.contains($0.id) }
        for id in ids { controllers[id] = nil }
        if let last = workspace.lastConversationID, ids.contains(last) {
            workspace.lastConversationID = nil
            persistWorkspaceSoon()
        }
        let database = app.database
        Task {
            try? await database.softDelete(conversationIDs: Array(ids), at: now)
            app.conversationsDeleted(removed)
        }
        let count = removed.count
        app.toast = Toast(
            message: count == 1 ? "Deleted “\(removed.first?.title ?? "chat")”" : "Deleted \(count) chats",
            actionTitle: "Undo",
            action: { [weak self] in
                guard let self else { return }
                Task { await self.app.recover(ids) }
            }
        )
    }

    func controller(for id: UUID) -> ChatController? {
        if let existing = controllers[id] { return existing }
        guard let conversation = conversation(id) else { return nil }
        let controller = ChatController(conversation: conversation, workspace: self)
        controllers[id] = controller
        return controller
    }

    func conversationOpened(_ id: UUID) {
        guard workspace.lastConversationID != id else { return }
        workspace.lastConversationID = id
        persistWorkspaceSoon()
    }

    // MARK: Settings for this model

    func updateWorkspace(_ change: (inout Workspace) -> Void) {
        change(&workspace)
        persistWorkspaceSoon()
        for controller in controllers.values { controller.settingsDidChange() }
    }

    private func persistWorkspaceSoon() {
        saveTask?.cancel()
        let snapshot = workspace
        saveTask = Task { [app] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            await app.saveWorkspace(snapshot)
        }
    }

    // MARK: Tool permissions

    func reloadGrants() async {
        grants = (try? await app.database.toolGrants(workspaceID: workspace.id)) ?? []
    }

    func resolvePermission(callID: String, decision: PermissionDecision) {
        guard let request = pendingPermissions.removeValue(forKey: callID) else { return }
        switch decision {
        case .alwaysTool:
            addGrant(ToolGrant(workspaceID: workspace.id, scope: .tool, target: request.tool.key, label: request.tool.name))
        case .alwaysServer:
            addGrant(ToolGrant(workspaceID: workspace.id, scope: .server, target: request.tool.sourceID, label: request.tool.sourceName))
        default:
            break
        }
        Haptics.tap()
        permissionContinuations.removeValue(forKey: callID)?.resume(returning: decision)
        controllers[request.conversationID]?.permissionResolved()
    }

    private func addGrant(_ grant: ToolGrant) {
        grants.append(grant)
        Task { try? await app.database.save(grant) }
    }

    func revokeGrant(_ grant: ToolGrant) {
        grants.removeAll { $0.id == grant.id }
        Task { try? await app.database.deleteGrant(id: grant.id) }
    }

    func resolveContinue(_ shouldContinue: Bool) {
        pendingContinue = nil
        continueContinuation?.resume(returning: shouldContinue)
        continueContinuation = nil
    }

    /// Denies everything waiting for this conversation (used when a generation is stopped).
    func cancelPending(conversationID: UUID) {
        for (id, request) in pendingPermissions where request.conversationID == conversationID {
            resolvePermission(callID: id, decision: .deny)
        }
        if pendingContinue?.conversationID == conversationID { resolveContinue(false) }
    }

    func pendingPermissions(for conversationID: UUID) -> [ToolPermissionRequest] {
        pendingPermissions.values.filter { $0.conversationID == conversationID }.sorted { $0.call.id < $1.call.id }
    }

    // MARK: Sampling for MCP servers

    func sample(_ request: MCPSamplingRequest) async throws -> String {
        var messages: [ChatMessage] = []
        if let system = request.systemPrompt { messages.append(.text(.system, system)) }
        for message in request.messages {
            messages.append(.text(message.role == "assistant" ? .assistant : .user, message.text))
        }
        var settings = try effectiveSettings(for: nil)
        settings.sampling[.maxTokens] = ResolvedValue(value: .int(request.maxTokens), source: .connection)
        if let temperature = request.temperature {
            settings.sampling[.temperature] = ResolvedValue(value: .double(temperature), source: .connection)
        }
        let provider = ProviderFactory.make(connection: connection, apiKey: apiKey)
        var accumulator = StreamAccumulator(splitter: ReasoningSplitter(format: profile.reasoning))
        for try await event in provider.stream(ChatRequest(model: workspace.modelID, messages: messages, settings: settings)) {
            _ = accumulator.apply(event)
        }
        return accumulator.currentText
    }
}

// MARK: - AgenticDelegate

extension WorkspaceModel: AgenticDelegate {
    func requestPermission(_ request: ToolPermissionRequest) async -> PermissionDecision {
        if grants.contains(where: { $0.covers(request.tool) }) {
            return .allowOnce
        }
        return await withCheckedContinuation { continuation in
            pendingPermissions[request.call.id] = request
            permissionContinuations[request.call.id] = continuation
            controllers[request.conversationID]?.permissionRequested(request)
            Haptics.warning()
        }
    }

    func requestContinue(conversationID: UUID, turns: Int) async -> Bool {
        await withCheckedContinuation { continuation in
            continueContinuation?.resume(returning: false)
            continueContinuation = continuation
            pendingContinue = (conversationID, turns)
        }
    }

    func takeSteeringMessage(conversationID: UUID) async -> String? {
        controllers[conversationID]?.takeSteeringMessage()
    }
}
