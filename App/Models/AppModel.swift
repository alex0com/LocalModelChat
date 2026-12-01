import GueeeCore
import GueeeLocal
import GueeeMCP
import Observation
import SwiftUI

/// A short message shown at the bottom of the screen, optionally with an action (Undo).
struct Toast: Identifiable, Equatable {
    let id = UUID()
    var message: String
    var actionTitle: String?
    var action: (@MainActor () -> Void)?
    var isError = false

    static func == (lhs: Toast, rhs: Toast) -> Bool { lhs.id == rhs.id }
}

/// What the app knows about a server right now.
struct ServerState: Equatable {
    var status: ServerStatus = .unknown
    var capabilities = ServerCapabilities()
    var checkedAt: Date?
}

/// App-wide state shared by every window: storage, servers, workspaces (one per server and
/// model), MCP servers and settings.
@MainActor
@Observable
final class AppModel {
    static let shared = AppModel()

    let database: AppDatabase
    let secrets: KeychainSecretStore
    let settingsStore = SettingsStore()
    let mcpHost: MCPHost
    let interactions = InteractionCenter()
    /// Models that run on this device (MLX and Apple's model).
    let onDevice = OnDeviceLibrary()
    @ObservationIgnored private let mcpBridge: MCPDelegateBridge

    private(set) var connections: [ServerConnection] = []
    /// All workspaces, listed or not.
    private(set) var workspaces: [Workspace] = []
    private(set) var conversationCounts: [UUID: Int] = [:]
    private(set) var deletedConversations: [Conversation] = []
    private(set) var servers: [UUID: ServerState] = [:]
    private(set) var mcpServers: [MCPServerConfig] = []
    private(set) var mcpStates: [UUID: MCPServerState] = [:]
    private(set) var isLoaded = false
    var startupError: String?
    var toast: Toast?

    @ObservationIgnored private var workspaceModels: [UUID: WorkspaceModel] = [:]
    @ObservationIgnored private var pollTask: Task<Void, Never>?

    var settings: AppSettings { settingsStore.settings }

    private init() {
        let secrets = KeychainSecretStore()
        self.secrets = secrets
        do {
            database = try AppDatabase.open(at: AppDatabase.defaultURL())
        } catch {
            startupError = "Couldn't open the database: \(error.localizedDescription). Chats won't be saved."
            database = try! AppDatabase.inMemory()
        }
        let bridge = MCPDelegateBridge()
        mcpBridge = bridge
        mcpHost = MCPHost(secrets: secrets, delegate: bridge)
        bridge.app = self
        Haptics.isEnabled = settingsStore.settings.haptics
        OnDeviceProvider.register()
        Task { await load() }
    }

    func load() async {
        do {
            connections = try await database.connections()
            workspaces = try await database.workspaces()
            conversationCounts = try await database.conversationCounts()
            deletedConversations = try await database.allDeletedConversations()
            mcpServers = try await database.mcpServers()
        } catch {
            startupError = error.localizedDescription
        }
        await ensureOnDeviceConnection()
        await mcpHost.setHandshakeTimeout(settings.mcpHandshakeTimeoutSeconds)
        await mcpHost.update(servers: mcpServers)
        observeMCP()
        isLoaded = true
        let keepDays = settings.keepDeletedDays
        let retention = settings.toolLogRetentionDays
        Task.detached(priority: .background) { [database] in
            _ = try? await database.purgeDeleted(before: Date().addingTimeInterval(-Double(keepDays) * 86_400))
            try? await database.pruneToolLog(before: Date().addingTimeInterval(-Double(retention) * 86_400))
        }
        startPolling()
    }

    private func observeMCP() {
        Task { [weak self] in
            guard let stream = await self?.mcpHost.observe() else { return }
            for await states in stream {
                guard let self else { return }
                self.mcpStates = Dictionary(uniqueKeysWithValues: states.map { ($0.id, $0) })
            }
        }
    }

    // MARK: App lifecycle

    func scenePhaseChanged(_ phase: ScenePhase) {
        switch phase {
        case .active:
            startPolling()
        case .background:
            pollTask?.cancel()
            pollTask = nil
            // iOS doesn't let apps use the GPU in the background, so on-device replies stop
            // here; the reply shows as stopped, with Continue and Retry.
            for model in workspaceModels.values where model.connection.isOnDevice {
                model.stopAllGenerations()
            }
            BackgroundActivity.shared.appMovedToBackground()
        default:
            break
        }
    }

    // MARK: Server status

    private func startPolling() {
        guard isLoaded, pollTask == nil else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.refreshAllServers()
                let anyOffline = self.servers.values.contains { !$0.status.isOnline }
                try? await Task.sleep(for: .seconds(anyOffline ? 10 : 30))
            }
        }
    }

    func refreshAllServers() async {
        await withTaskGroup(of: Void.self) { group in
            for connection in connections {
                group.addTask { await self.refreshServer(connection.id) }
            }
        }
    }

    func refreshServer(_ connectionID: UUID) async {
        guard let connection = connection(connectionID) else { return }
        let result = await ServerProbe(connection: connection, apiKey: apiKey(for: connection)).probe()
        var state = servers[connectionID] ?? ServerState()
        state.status = result.status
        if result.capabilities.reachable { state.capabilities = result.capabilities }
        state.checkedAt = Date()
        servers[connectionID] = state
    }

    func serverState(_ connectionID: UUID) -> ServerState {
        servers[connectionID] ?? ServerState()
    }

    // MARK: On-device models

    /// The built-in "server" for models that run on this device.
    var onDeviceConnection: ServerConnection? {
        connections.first(where: \.isOnDevice)
    }

    /// Servers in list order: this device first, then the servers the user added.
    var orderedConnections: [ServerConnection] {
        connections.filter(\.isOnDevice) + networkConnections
    }

    /// Network servers the user added (not the built-in on-device one).
    var networkConnections: [ServerConnection] {
        connections.filter { !$0.isOnDevice }
    }

    var isGeneratingOnDevice: Bool {
        workspaceModels.values.contains { model in
            model.connection.isOnDevice && model.controllers.values.contains(where: \.isGenerating)
        }
    }

    /// Creates the on-device server the first time the app runs.
    private func ensureOnDeviceConnection() async {
        guard onDeviceConnection == nil else { return }
        let name = UIDevice.current.userInterfaceIdiom == .pad ? "On This iPad" : "On This iPhone"
        let connection = ServerConnection.onDevice(name: name)
        try? await database.save(connection)
        connections.insert(connection, at: 0)
    }

    /// Opens a downloaded model and, the first time, reads its thinking switch from the chat
    /// template that came with it.
    private func prepareOnDeviceWorkspace(_ workspace: Workspace) {
        guard workspace.thinkingTemplate == nil, workspace.modelID != LocalModelCatalog.appleModelID,
              connection(workspace.connectionID)?.isOnDevice == true else { return }
        Task {
            guard let template = await onDevice.thinkingTemplate(for: workspace.modelID) else { return }
            if let model = workspaceModels[workspace.id] {
                model.updateWorkspace { $0.thinkingTemplate = template }
            } else if var stored = self.workspace(workspace.id) {
                stored.thinkingTemplate = template
                await saveWorkspace(stored)
            }
        }
    }

    // MARK: Connections (servers)

    func connection(_ id: UUID) -> ServerConnection? {
        connections.first { $0.id == id }
    }

    func apiKey(for connection: ServerConnection) -> String? {
        connection.apiKeyRef.flatMap { secrets.secret(for: $0) }
    }

    @discardableResult
    func saveConnection(_ connection: ServerConnection, apiKey: String? = nil) async -> ServerConnection {
        var updated = connection
        updated.updatedAt = Date()
        if let apiKey {
            let ref = updated.apiKeyRef ?? SecretRef.apiKey(for: updated.id)
            try? secrets.setSecret(apiKey, for: ref)
            updated.apiKeyRef = apiKey.isEmpty ? nil : ref
        }
        try? await database.save(updated)
        if let index = connections.firstIndex(where: { $0.id == updated.id }) {
            connections[index] = updated
        } else {
            connections.append(updated)
        }
        for model in workspaceModels.values where model.connection.id == updated.id {
            model.connectionChanged(updated)
        }
        Task { await refreshServer(updated.id) }
        return updated
    }

    /// Deletes a server with all its models' chats (permanently).
    func deleteConnection(_ connection: ServerConnection) async {
        guard !connection.isOnDevice else { return }
        for workspace in workspaces where workspace.connectionID == connection.id {
            workspaceModels.removeValue(forKey: workspace.id)?.stop()
        }
        if let ref = connection.apiKeyRef { try? secrets.setSecret(nil, for: ref) }
        try? await database.deleteConnection(id: connection.id)
        connections.removeAll { $0.id == connection.id }
        workspaces.removeAll { $0.connectionID == connection.id }
        servers[connection.id] = nil
        await reloadCounts()
    }

    // MARK: Workspaces (one per server and model)

    /// Workspaces shown under a server in the Models list.
    func listedWorkspaces(for connectionID: UUID) -> [Workspace] {
        workspaces.filter { $0.connectionID == connectionID && $0.isListed }.sorted { $0.sortIndex < $1.sortIndex }
    }

    func workspace(_ id: UUID) -> Workspace? {
        workspaces.first { $0.id == id }
    }

    func workspace(connectionID: UUID, modelID: String) -> Workspace? {
        workspaces.first { $0.connectionID == connectionID && $0.modelID == modelID }
    }

    /// Opens (creating if needed) the one workspace for `modelID` on `connection`.
    @discardableResult
    func openWorkspace(connectionID: UUID, modelID: String) async -> Workspace? {
        do {
            let workspace = try await database.openWorkspace(connectionID: connectionID, modelID: modelID)
            replaceWorkspace(workspace)
            prepareOnDeviceWorkspace(workspace)
            return workspace
        } catch {
            showError("Couldn't open \(ModelNameFormatter.shortName(modelID)): \(error.localizedDescription)")
            return nil
        }
    }

    func workspaceModel(for id: UUID) -> WorkspaceModel? {
        if let existing = workspaceModels[id] { return existing }
        guard let workspace = workspace(id), let connection = connection(workspace.connectionID) else { return nil }
        let model = WorkspaceModel(app: self, workspace: workspace, connection: connection)
        workspaceModels[id] = model
        model.start()
        return model
    }

    func saveWorkspace(_ workspace: Workspace) async {
        var updated = workspace
        updated.updatedAt = Date()
        try? await database.save(updated)
        replaceWorkspace(updated)
    }

    private func replaceWorkspace(_ workspace: Workspace) {
        if let index = workspaces.firstIndex(where: { $0.id == workspace.id }) {
            workspaces[index] = workspace
        } else {
            workspaces.append(workspace)
        }
        workspaceModels[workspace.id]?.workspaceChangedElsewhere(workspace)
    }

    /// Removes a model from the Models list. Its chats go to Recently Deleted; its settings stay.
    func removeWorkspace(_ workspace: Workspace) async {
        workspaceModels.removeValue(forKey: workspace.id)?.stop()
        try? await database.unlistWorkspace(id: workspace.id)
        if let index = workspaces.firstIndex(where: { $0.id == workspace.id }) {
            workspaces[index].isListed = false
            workspaces[index].lastConversationID = nil
        }
        await reloadCounts()
        await reloadDeleted()
    }

    func moveWorkspaces(connectionID: UUID, from source: IndexSet, to destination: Int) {
        var listed = listedWorkspaces(for: connectionID)
        listed.move(fromOffsets: source, toOffset: destination)
        for (index, workspace) in listed.enumerated() {
            if let position = workspaces.firstIndex(where: { $0.id == workspace.id }) {
                workspaces[position].sortIndex = index
            }
        }
        let ids = listed.map(\.id)
        Task { try? await database.saveWorkspaceOrder(ids) }
    }

    func reloadCounts() async {
        conversationCounts = (try? await database.conversationCounts()) ?? conversationCounts
    }

    // MARK: Recently Deleted (all workspaces)

    func reloadDeleted() async {
        deletedConversations = (try? await database.allDeletedConversations()) ?? deletedConversations
    }

    func conversationsDeleted(_ conversations: [Conversation]) {
        deletedConversations.insert(contentsOf: conversations, at: 0)
        Task { await reloadCounts() }
    }

    func recover(_ ids: Set<UUID>) async {
        try? await database.restore(conversationIDs: Array(ids))
        workspaces = (try? await database.workspaces()) ?? workspaces
        deletedConversations.removeAll { ids.contains($0.id) }
        for model in workspaceModels.values { await model.reloadConversations() }
        await reloadCounts()
    }

    func purge(_ ids: Set<UUID>) async {
        deletedConversations.removeAll { ids.contains($0.id) }
        try? await database.purge(conversationIDs: Array(ids))
    }

    // MARK: Continue with another model

    /// Copies a chat's current branch into a new chat of `modelID` on the same server and returns
    /// the new chat's workspace and ID.
    func continueConversation(_ conversation: Conversation, connectionID: UUID, modelID: String) async -> (workspaceID: UUID, conversationID: UUID)? {
        guard let target = await openWorkspace(connectionID: connectionID, modelID: modelID) else { return nil }
        do {
            let messages = try await database.messages(conversationID: conversation.id)
            let copy = ConversationCopier.copy(conversation, messages: messages, to: target.id)
            try await database.save(copy.conversation)
            for message in copy.messages {
                try await database.save(message, workspaceID: target.id, indexText: true)
            }
            await workspaceModels[target.id]?.reloadConversations()
            await reloadCounts()
            return (target.id, copy.conversation.id)
        } catch {
            showError("Couldn't copy the chat: \(error.localizedDescription)")
            return nil
        }
    }

    // MARK: MCP servers

    func saveMCPServer(_ server: MCPServerConfig, secrets values: [String: String] = [:]) async {
        var updated = server
        for (key, value) in values {
            try? secrets.setSecret(value, for: updated.secretRef(for: key))
            updated.secretKeys.insert(key)
        }
        let index = mcpServers.firstIndex { $0.id == updated.id }
        try? await database.save(updated, sortIndex: index ?? mcpServers.count)
        if let index {
            mcpServers[index] = updated
        } else {
            mcpServers.append(updated)
        }
        await mcpHost.update(servers: mcpServers)
    }

    func deleteMCPServer(_ server: MCPServerConfig) async {
        for key in server.secretKeys { try? secrets.setSecret(nil, for: server.secretRef(for: key)) }
        try? await database.deleteMCPServer(id: server.id)
        mcpServers.removeAll { $0.id == server.id }
        await mcpHost.update(servers: mcpServers)
    }

    struct MCPImportResult {
        var added: [String]
        var skippedExisting: [String]
        var skippedStdio: [String]
    }

    /// Imports an `mcpServers` JSON file. Servers that run as local programs (stdio) are skipped:
    /// iPhone and iPad can't start them.
    func importMCPServers(from data: Data) async throws -> MCPImportResult {
        let imported = try MCPServersJSON.parse(data)
        var result = MCPImportResult(added: [], skippedExisting: [], skippedStdio: [])
        for server in imported {
            if case .stdio = server.transport {
                result.skippedStdio.append(server.name)
            } else if mcpServers.contains(where: { $0.name == server.name }) {
                result.skippedExisting.append(server.name)
            } else {
                await saveMCPServer(server)
                result.added.append(server.name)
            }
        }
        return result
    }

    // MARK: Settings

    func settingsChanged() {
        Haptics.isEnabled = settings.haptics
        for model in workspaceModels.values { model.settingsChanged() }
    }

    // MARK: Toasts

    func showError(_ message: String) {
        Haptics.error()
        toast = Toast(message: message, isError: true)
    }

    func showInfo(_ message: String) {
        toast = Toast(message: message)
    }

    /// The workspace that should answer MCP sampling requests: the most recently used one.
    var activeWorkspaceModel: WorkspaceModel? {
        workspaceModels.values.max { ($0.workspace.lastOpenedAt ?? .distantPast) < ($1.workspace.lastOpenedAt ?? .distantPast) }
    }
}
