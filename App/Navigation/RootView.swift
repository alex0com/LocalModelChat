import GueeeCore
import SwiftUI

/// The window: Models (by server) → Chats → Chat. Three columns on iPad, a push stack on iPhone.
struct RootView: View {
    let initialWorkspaceID: UUID?

    @Environment(AppModel.self) private var app
    @State private var navigator: Navigator?
    @SceneStorage("workspaceID") private var storedWorkspaceID: String?
    @SceneStorage("conversationID") private var storedConversationID: String?

    var body: some View {
        Group {
            if let navigator {
                SplitView(navigator: navigator)
                    .onChange(of: navigator.workspaceID) { _, id in storedWorkspaceID = id?.uuidString }
                    .onChange(of: navigator.conversationID) { _, id in storedConversationID = id?.uuidString }
            } else {
                ProgressView()
            }
        }
        .task {
            if navigator == nil { navigator = Navigator(app: app) }
        }
        .onChange(of: app.isLoaded, initial: true) { _, loaded in
            guard loaded, let navigator else { return }
            restore(navigator)
        }
        .onChange(of: navigator == nil) { _, _ in
            if app.isLoaded, let navigator { restore(navigator) }
        }
    }

    private func restore(_ navigator: Navigator) {
        // First launch: nothing set up yet (the built-in on-device server doesn't count).
        if app.networkConnections.isEmpty && app.workspaces.isEmpty {
            navigator.sheet = .addServer
            return
        }
        navigator.restore(
            workspaceID: initialWorkspaceID ?? storedWorkspaceID.flatMap(UUID.init(uuidString:)),
            conversationID: initialWorkspaceID == nil ? storedConversationID.flatMap(UUID.init(uuidString:)) : nil
        )
    }
}

private struct SplitView: View {
    @Bindable var navigator: Navigator
    @Environment(AppModel.self) private var app
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        NavigationSplitView(columnVisibility: $navigator.columnVisibility, preferredCompactColumn: $navigator.compactColumn) {
            ModelsListView(navigator: navigator)
                .navigationSplitViewColumnWidth(min: 260, ideal: 300, max: 360)
        } content: {
            Group {
                switch navigator.sidebarSelection {
                case .workspace(let id):
                    if let workspace = app.workspaceModel(for: id) {
                        ChatListView(workspace: workspace, navigator: navigator)
                    } else {
                        ContentUnavailableView("Model not found", systemImage: "questionmark.circle")
                    }
                case .recentlyDeleted:
                    RecentlyDeletedView(navigator: navigator)
                case nil:
                    ContentUnavailableView {
                        Label("Choose a Model", systemImage: "cpu")
                    } description: {
                        Text("Pick a model on one of your servers to see its chats.")
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 280, ideal: 320, max: 420)
        } detail: {
            if let workspace = navigator.workspaceModel, let controller = navigator.chatController {
                ChatView(workspace: workspace, controller: controller, navigator: navigator)
                    .id(controller.id)
            } else {
                ContentUnavailableView {
                    Label("No Chat Selected", systemImage: "bubble.left.and.bubble.right")
                } description: {
                    Text(navigator.workspaceModel == nil ? "Choose a model, then a chat." : "Choose a chat or start a new one.")
                } actions: {
                    if navigator.workspaceModel != nil {
                        Button("New Chat", systemImage: "square.and.pencil") { navigator.newChat() }
                            .buttonStyle(.borderedProminent)
                    }
                }
            }
        }
        .focusedSceneValue(\.navigator, navigator)
        .onChange(of: sizeClass, initial: true) { _, sizeClass in
            navigator.isCompact = sizeClass == .compact
        }
        .sheet(item: $navigator.sheet, onDismiss: navigator.sheetDidDismiss) { sheet in
            sheetContent(sheet)
        }
        .sheet(item: Binding(get: { app.interactions.current }, set: { if $0 == nil { app.interactions.finish(.cancel) } })) { request in
            InteractionSheet(request: request)
        }
        .overlay(alignment: .bottom) {
            ToastView()
        }
        .onReceive(NotificationCenter.default.publisher(for: .openConversation)) { note in
            if let id = note.userInfo?["conversationID"] as? UUID { navigator.openConversation(id) }
        }
        .alert("Storage Problem", isPresented: Binding(get: { app.startupError != nil }, set: { if !$0 { app.startupError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(app.startupError ?? "")
        }
    }

    private var modelLibrary: some View {
        ModelLibraryView { modelID in
            guard let device = app.onDeviceConnection else { return }
            navigator.dismissSheet { navigator.openModel(connectionID: device.id, modelID: modelID) }
        }
    }

    @ViewBuilder
    private func sheetContent(_ sheet: Navigator.Sheet) -> some View {
        switch sheet {
        case .settings:
            SettingsView(navigator: navigator)
        case .addServer:
            AddServerView(onFinish: { connection, modelID in
                navigator.dismissSheet {
                    if let modelID { navigator.openModel(connectionID: connection.id, modelID: modelID, newChat: true) }
                }
            }, onOnDevice: {
                navigator.dismissSheet { navigator.sheet = .modelLibrary }
            })
        case .editServer(let id):
            NavigationStack {
                ServerEditorView(connectionID: id)
            }
        case .modelLibrary:
            modelLibrary
        case .addModel(let connectionID) where app.connection(connectionID)?.isOnDevice == true:
            modelLibrary
        case .otherModel(let connectionID) where app.connection(connectionID)?.isOnDevice == true:
            modelLibrary
        case .addModel(let connectionID), .otherModel(let connectionID):
            ModelPickerSheet(connectionID: connectionID, title: "Add Model", actionLabel: "Open") { modelID in
                navigator.dismissSheet { navigator.openModel(connectionID: connectionID, modelID: modelID) }
            }
        case .continueWithModel(let conversationID, let workspaceID):
            if let workspace = app.workspace(workspaceID) {
                ModelPickerSheet(
                    connectionID: workspace.connectionID,
                    title: "Continue with Another Model",
                    actionLabel: "Continue",
                    excludedModelID: workspace.modelID,
                    footer: "The chat is copied to the model you choose. The original stays here."
                ) { modelID in
                    navigator.dismissSheet {
                        Task {
                            guard let conversation = try? await app.database.conversation(id: conversationID),
                                  let result = await app.continueConversation(conversation, connectionID: workspace.connectionID, modelID: modelID)
                            else { return }
                            navigator.open(workspaceID: result.workspaceID, conversationID: result.conversationID)
                        }
                    }
                }
            }
        }
    }
}

/// The Undo / error banner at the bottom of the window.
struct ToastView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        if let toast = app.toast {
            HStack(spacing: 12) {
                Image(systemName: toast.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                    .foregroundStyle(toast.isError ? .red : .secondary)
                Text(toast.message)
                    .font(.subheadline)
                    .lineLimit(3)
                if let title = toast.actionTitle, let action = toast.action {
                    Button(title) {
                        action()
                        app.toast = nil
                    }
                    .font(.subheadline.weight(.semibold))
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(.regularMaterial, in: Capsule())
            .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
            .padding(.horizontal, 16)
            .padding(.bottom, 90)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .id(toast.id)
            .task(id: toast.id) {
                try? await Task.sleep(for: .seconds(toast.actionTitle == nil ? 4 : 6))
                if app.toast?.id == toast.id {
                    withAnimation { app.toast = nil }
                }
            }
            .accessibilityElement(children: .combine)
        }
    }
}
