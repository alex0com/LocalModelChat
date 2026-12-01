import GueeeCore
import GueeeLocal
import SwiftUI

/// First column: one section per server; each row is a model you've added (a workspace).
struct ModelsListView: View {
    @Bindable var navigator: Navigator
    @Environment(AppModel.self) private var app
    @Environment(\.openWindow) private var openWindow
    @Environment(\.supportsMultipleWindows) private var supportsMultipleWindows
    @State private var removing: Workspace?
    @State private var deletingServer: ServerConnection?

    var body: some View {
        List(selection: $navigator.sidebarSelection) {
            ForEach(app.orderedConnections) { connection in
                Section {
                    ForEach(app.listedWorkspaces(for: connection.id)) { workspace in
                        WorkspaceRow(workspace: workspace, connection: connection)
                            .tag(SidebarItem.workspace(workspace.id))
                            .swipeActions(edge: .trailing) {
                                Button("Remove", systemImage: "minus.circle", role: .destructive) { confirmRemove(workspace) }
                            }
                            .contextMenu {
                                Button("New Chat", systemImage: "square.and.pencil") {
                                    navigator.open(workspaceID: workspace.id, newChat: true)
                                }
                                if supportsMultipleWindows {
                                    Button("Open in New Window", systemImage: "macwindow.badge.plus") {
                                        openWindow(value: workspace.id)
                                    }
                                }
                                Divider()
                                Button("Remove from List", systemImage: "minus.circle", role: .destructive) { confirmRemove(workspace) }
                            }
                    }
                    .onMove { source, destination in
                        app.moveWorkspaces(connectionID: connection.id, from: source, to: destination)
                    }
                    Button {
                        navigator.sheet = connection.isOnDevice ? .modelLibrary : .addModel(connectionID: connection.id)
                    } label: {
                        Label(connection.isOnDevice ? "Get Models…" : "Add Model…", systemImage: connection.isOnDevice ? "arrow.down.circle" : "plus")
                            .foregroundStyle(.tint)
                    }
                } header: {
                    ServerHeader(connection: connection, navigator: navigator) {
                        deletingServer = connection
                    }
                }
            }

            Section {
                Button {
                    navigator.sheet = .addServer
                } label: {
                    Label("Add Server…", systemImage: "server.rack")
                        .foregroundStyle(.tint)
                }
                if !app.deletedConversations.isEmpty {
                    Label {
                        Text("Recently Deleted")
                    } icon: {
                        Image(systemName: "trash")
                    }
                    .badge(app.deletedConversations.count)
                    .tag(SidebarItem.recentlyDeleted)
                }
            }
        }
        .listStyle(.sidebar)
        .navigationTitle("Models")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("Settings", systemImage: "gearshape") { navigator.sheet = .settings }
            }
            ToolbarItem(placement: .topBarTrailing) {
                EditButton()
            }
        }
        .refreshable { await app.refreshAllServers() }
        .overlay {
            if app.isLoaded && app.connections.isEmpty {
                ContentUnavailableView {
                    Label("No Servers", systemImage: "server.rack")
                } description: {
                    Text("Add the server that runs your models: any OpenAI-compatible server on your network, OpenAI, or Anthropic.")
                } actions: {
                    Button("Add Server") { navigator.sheet = .addServer }
                        .buttonStyle(.borderedProminent)
                }
            }
        }
        .confirmationDialog(
            "Remove \(removing?.displayName ?? "model")?",
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            titleVisibility: .visible,
            presenting: removing
        ) { workspace in
            Button("Remove", role: .destructive) {
                if navigator.workspaceID == workspace.id { navigator.sidebarSelection = nil }
                Task { await app.removeWorkspace(workspace) }
            }
        } message: { workspace in
            let count = app.conversationCounts[workspace.id] ?? 0
            Text(count == 0
                 ? "The model is removed from the list. You can add it again at any time."
                 : "Its \(count) chat\(count == 1 ? "" : "s") move to Recently Deleted. Adding the model again brings back its settings.")
        }
        .confirmationDialog(
            "Delete \(deletingServer?.name ?? "server")?",
            isPresented: Binding(get: { deletingServer != nil }, set: { if !$0 { deletingServer = nil } }),
            titleVisibility: .visible,
            presenting: deletingServer
        ) { connection in
            Button("Delete Server and Chats", role: .destructive) {
                if let id = navigator.workspaceID, app.workspace(id)?.connectionID == connection.id {
                    navigator.sidebarSelection = nil
                }
                Task { await app.deleteConnection(connection) }
            }
        } message: { connection in
            let workspaces = app.workspaces.filter { $0.connectionID == connection.id }
            let chats = workspaces.reduce(0) { $0 + (app.conversationCounts[$1.id] ?? 0) }
            Text("This deletes the server, its \(workspaces.count) model\(workspaces.count == 1 ? "" : "s") and \(chats) chat\(chats == 1 ? "" : "s") permanently. This can't be undone.")
        }
    }

    private func confirmRemove(_ workspace: Workspace) {
        if (app.conversationCounts[workspace.id] ?? 0) == 0 {
            if navigator.workspaceID == workspace.id { navigator.sidebarSelection = nil }
            Task { await app.removeWorkspace(workspace) }
        } else {
            removing = workspace
        }
    }
}

/// A model under its server.
private struct WorkspaceRow: View {
    let workspace: Workspace
    let connection: ServerConnection
    @Environment(AppModel.self) private var app

    var body: some View {
        let state = app.serverState(connection.id)
        let remote = state.capabilities.model(id: workspace.modelID)
        let missing = connection.isOnDevice
            ? workspace.modelID != LocalModelCatalog.appleModelID && !app.onDevice.isInstalled(workspace.modelID)
            : state.capabilities.reachable && !state.capabilities.models.isEmpty && remote == nil
        HStack(spacing: 10) {
            Image(systemName: workspace.modelID == LocalModelCatalog.appleModelID ? "apple.intelligence" : "cpu")
                .foregroundStyle(missing ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.tint))
            VStack(alignment: .leading, spacing: 2) {
                Text(workspace.modelID == LocalModelCatalog.appleModelID ? "Apple On-Device Model" : displayName)
                    .lineLimit(1)
                    .foregroundStyle(missing ? .secondary : .primary)
                if missing {
                    Text(connection.isOnDevice ? "Not downloaded" : "Not on server")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if let status = memoryStatus {
                    Text(status)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 4)
        }
        .badge(app.conversationCounts[workspace.id] ?? 0)
        .accessibilityElement(children: .combine)
    }

    /// Catalog name for downloaded models (e.g. "Qwen3.5 4B"), otherwise the short model ID.
    private var displayName: String {
        guard connection.isOnDevice else { return workspace.displayName }
        return app.onDevice.installedModel(workspace.modelID)?.entry.name ?? LocalModelCatalog.entry(id: workspace.modelID)?.name ?? workspace.displayName
    }

    /// "In memory" / "Loading…" for the on-device model the runtime holds.
    private var memoryStatus: String? {
        guard connection.isOnDevice else { return nil }
        switch app.onDevice.runtimeState {
        case .loaded(let id) where id == workspace.modelID: return "In memory"
        case .loading(let id, _) where id == workspace.modelID: return "Loading…"
        default: return nil
        }
    }
}

/// Section header: server name, status, engine; a menu with server actions.
private struct ServerHeader: View {
    let connection: ServerConnection
    let navigator: Navigator
    let onDelete: () -> Void
    @Environment(AppModel.self) private var app

    var body: some View {
        let status = app.serverState(connection.id).status
        Menu {
            if connection.isOnDevice {
                Button("Model Library…", systemImage: "arrow.down.circle") { navigator.sheet = .modelLibrary }
                Button("Default Settings…", systemImage: "slider.horizontal.3") { navigator.sheet = .editServer(connection.id) }
                Button("Free Memory", systemImage: "memorychip") { Task { await app.onDevice.unload() } }
                    .disabled(app.onDevice.activeModelID == nil)
            } else {
                Button("Add Model…", systemImage: "plus") { navigator.sheet = .addModel(connectionID: connection.id) }
                Button("Edit Server…", systemImage: "slider.horizontal.3") { navigator.sheet = .editServer(connection.id) }
                Button("Check Now", systemImage: "arrow.clockwise") { Task { await app.refreshServer(connection.id) } }
                Divider()
                Button("Delete Server…", systemImage: "trash", role: .destructive, action: onDelete)
            }
        } label: {
            HStack(spacing: 6) {
                if connection.isOnDevice {
                    Image(systemName: UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone")
                        .foregroundStyle(.secondary)
                } else {
                    StatusDot(status: status)
                }
                Text(connection.name)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "ellipsis.circle")
                    .foregroundStyle(.tint)
            }
        }
        .accessibilityLabel("\(connection.name), \(status.label)")
    }
}

/// Green / red / gray server status dot.
struct StatusDot: View {
    let status: ServerStatus

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 8, height: 8)
            .accessibilityHidden(true)
    }

    private var color: Color {
        switch status {
        case .online: .green
        case .offline: .red
        case .unknown: .gray
        }
    }
}
