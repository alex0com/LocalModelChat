import GueeeCore
import SwiftUI

/// Chats deleted in the last N days, from every model. Recover brings back the model too.
struct RecentlyDeletedView: View {
    let navigator: Navigator
    @Environment(AppModel.self) private var app
    @State private var confirmDeleteAll = false

    var body: some View {
        List {
            Section {
                ForEach(app.deletedConversations) { conversation in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(conversation.title).font(.body.weight(.medium)).lineLimit(1)
                        HStack(spacing: 6) {
                            if let workspace = app.workspace(conversation.workspaceID) {
                                Label(workspace.displayName, systemImage: "cpu")
                                    .labelStyle(.titleAndIcon)
                            }
                            Spacer()
                            if let deletedAt = conversation.deletedAt {
                                Text(daysLeft(deletedAt))
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                    .swipeActions(edge: .trailing) {
                        Button("Delete", systemImage: "trash", role: .destructive) {
                            Task { await app.purge([conversation.id]) }
                        }
                    }
                    .swipeActions(edge: .leading) {
                        Button("Recover", systemImage: "arrow.uturn.backward") {
                            Task { await recover([conversation.id], open: conversation) }
                        }
                        .tint(.blue)
                    }
                    .contextMenu {
                        Button("Recover", systemImage: "arrow.uturn.backward") {
                            Task { await recover([conversation.id], open: conversation) }
                        }
                        Button("Delete Now", systemImage: "trash", role: .destructive) {
                            Task { await app.purge([conversation.id]) }
                        }
                    }
                }
            } footer: {
                Text("Chats are deleted permanently after \(app.settings.keepDeletedDays) days.")
            }
        }
        .navigationTitle("Recently Deleted")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("Recover All", systemImage: "arrow.uturn.backward") {
                        Task { await recover(Set(app.deletedConversations.map(\.id)), open: nil) }
                    }
                    Button("Delete All", systemImage: "trash", role: .destructive) { confirmDeleteAll = true }
                } label: {
                    Label("More", systemImage: "ellipsis.circle")
                }
                .disabled(app.deletedConversations.isEmpty)
            }
        }
        .overlay {
            if app.deletedConversations.isEmpty {
                ContentUnavailableView("No Deleted Chats", systemImage: "trash")
            }
        }
        .confirmationDialog("Delete all chats permanently?", isPresented: $confirmDeleteAll, titleVisibility: .visible) {
            Button("Delete All", role: .destructive) {
                Task { await app.purge(Set(app.deletedConversations.map(\.id))) }
            }
        } message: {
            Text("This can't be undone.")
        }
    }

    private func recover(_ ids: Set<UUID>, open conversation: Conversation?) async {
        await app.recover(ids)
        Haptics.success()
        if let conversation {
            navigator.open(workspaceID: conversation.workspaceID, conversationID: conversation.id)
        }
    }

    private func daysLeft(_ deletedAt: Date) -> String {
        let elapsed = Calendar.current.dateComponents([.day], from: deletedAt, to: Date()).day ?? 0
        let left = max(0, app.settings.keepDeletedDays - elapsed)
        return left == 1 ? "1 day left" : "\(left) days left"
    }
}
