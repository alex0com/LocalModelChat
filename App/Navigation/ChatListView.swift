import GueeeCore
import SwiftUI

/// Second column: the chats of one model, grouped by date, with search.
struct ChatListView: View {
    let workspace: WorkspaceModel
    @Bindable var navigator: Navigator
    @Environment(AppModel.self) private var app
    @State private var query = ""
    @State private var scope: SearchScope = .thisModel
    @State private var hits: [SearchHit] = []
    @State private var renaming: Conversation?
    @State private var renameText = ""
    @State private var confirmingDelete: Set<UUID>?

    enum SearchScope: Hashable {
        case thisModel, all
    }

    var body: some View {
        List(selection: $navigator.conversationID) {
            if query.isEmpty {
                ForEach(ConversationGrouping.sections(workspace.conversations)) { section in
                    Section(section.title) {
                        ForEach(section.conversations) { conversation in
                            ConversationRow(conversation: conversation, isGenerating: workspace.controllers[conversation.id]?.isGenerating == true)
                                .tag(conversation.id)
                                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                    Button("Delete", systemImage: "trash", role: .destructive) { delete([conversation.id]) }
                                }
                                .swipeActions(edge: .leading, allowsFullSwipe: true) {
                                    Button(conversation.isPinned ? "Unpin" : "Pin", systemImage: conversation.isPinned ? "pin.slash" : "pin") {
                                        workspace.togglePin(conversation.id)
                                    }
                                    .tint(.orange)
                                }
                                .contextMenu { menu(for: conversation) }
                        }
                    }
                }
            } else {
                SearchResultsSection(hits: hits, currentWorkspaceID: workspace.workspace.id, navigator: navigator)
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(workspace.displayName)
        .navigationSubtitle(app.connection(workspace.workspace.connectionID)?.name ?? "")
        .searchable(text: $query, isPresented: $navigator.isSearchPresented, prompt: "Search chats")
        .searchScopes($scope) {
            Text("This Model").tag(SearchScope.thisModel)
            Text("All Models").tag(SearchScope.all)
        }
        .task(id: SearchKey(query: query, scope: scope)) {
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            hits = (try? await app.database.search(query, workspaceID: scope == .all ? nil : workspace.workspace.id)) ?? []
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("New Chat", systemImage: "square.and.pencil") { navigator.newChat() }
            }
        }
        .refreshable {
            await workspace.reloadConversations()
            await workspace.refreshStatus()
        }
        .overlay {
            if query.isEmpty, workspace.hasLoadedConversations, workspace.conversations.isEmpty {
                ContentUnavailableView {
                    Label("No Chats", systemImage: "bubble.left.and.bubble.right")
                } description: {
                    Text("Chats with \(workspace.displayName) appear here.")
                } actions: {
                    Button("New Chat") { navigator.newChat() }
                        .buttonStyle(.borderedProminent)
                }
            } else if !query.isEmpty, hits.isEmpty {
                ContentUnavailableView.search(text: query)
            }
        }
        .alert("Rename Chat", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Title", text: $renameText)
            Button("Cancel", role: .cancel) {}
            Button("Rename") {
                if let renaming { workspace.rename(renaming.id, to: renameText) }
            }
        }
        .confirmationDialog(
            "Delete \(confirmingDelete?.count == 1 ? "this chat" : "\(confirmingDelete?.count ?? 0) chats")?",
            isPresented: Binding(get: { confirmingDelete != nil }, set: { if !$0 { confirmingDelete = nil } }),
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                if let ids = confirmingDelete { performDelete(ids) }
            }
        } message: {
            Text("Deleted chats stay in Recently Deleted for \(app.settings.keepDeletedDays) days.")
        }
    }

    @ViewBuilder
    private func menu(for conversation: Conversation) -> some View {
        Button("Rename…", systemImage: "pencil") {
            renameText = conversation.title
            renaming = conversation
        }
        Button(conversation.isPinned ? "Unpin" : "Pin", systemImage: conversation.isPinned ? "pin.slash" : "pin") {
            workspace.togglePin(conversation.id)
        }
        Button("Continue with Another Model…", systemImage: "arrow.triangle.branch") {
            navigator.sheet = .continueWithModel(conversationID: conversation.id, workspaceID: workspace.workspace.id)
        }
        Divider()
        Button("Delete", systemImage: "trash", role: .destructive) { delete([conversation.id]) }
    }

    private func delete(_ ids: Set<UUID>) {
        if app.settings.confirmDelete {
            confirmingDelete = ids
        } else {
            performDelete(ids)
        }
    }

    private func performDelete(_ ids: Set<UUID>) {
        if let selected = navigator.conversationID, ids.contains(selected) {
            navigator.conversationID = nil
        }
        workspace.delete(ids)
        Haptics.tap()
    }

    private struct SearchKey: Hashable {
        var query: String
        var scope: SearchScope
    }
}

/// A chat in the list: title, preview, time, pin and live dot.
struct ConversationRow: View {
    let conversation: Conversation
    var isGenerating = false

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                if conversation.isPinned {
                    Image(systemName: "pin.fill")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        .accessibilityLabel("Pinned")
                }
                Text(conversation.title)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                Spacer(minLength: 4)
                if isGenerating {
                    ProgressView()
                        .controlSize(.mini)
                        .accessibilityLabel("Generating")
                } else {
                    Text(conversation.updatedAt, format: .relative(presentation: .named, unitsStyle: .abbreviated))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            if !conversation.preview.isEmpty {
                Text(conversation.preview)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            } else if conversation.draft?.isEmpty == false {
                Text("Draft: \(conversation.draft?.text ?? "")")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

/// Search results; hits in other models open that model's workspace.
private struct SearchResultsSection: View {
    let hits: [SearchHit]
    let currentWorkspaceID: UUID
    let navigator: Navigator
    @Environment(AppModel.self) private var app

    var body: some View {
        Section {
            ForEach(hits) { hit in
                if hit.workspaceID == currentWorkspaceID {
                    row(hit).tag(hit.conversationID)
                } else {
                    Button {
                        navigator.open(workspaceID: hit.workspaceID, conversationID: hit.conversationID)
                    } label: {
                        row(hit)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func row(_ hit: SearchHit) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(hit.title).font(.body.weight(.medium)).lineLimit(1)
            if !hit.snippet.isEmpty {
                Text(hit.snippet).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
            }
            if hit.workspaceID != currentWorkspaceID, let workspace = app.workspace(hit.workspaceID) {
                Label(workspace.displayName, systemImage: "cpu")
                    .font(.caption)
                    .foregroundStyle(.tint)
            }
        }
    }
}
