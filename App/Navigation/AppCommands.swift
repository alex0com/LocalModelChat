import GueeeCore
import SwiftUI

/// Keyboard shortcuts, shown in the iPadOS menu bar and in the ⌘-hold overlay.
struct AppCommands: Commands {
    @FocusedValue(\.navigator) private var navigator
    @FocusedValue(\.chatController) private var chat

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Button("New Chat") { navigator?.newChat() }
                .keyboardShortcut("n", modifiers: .command)
                .disabled(navigator?.workspaceModel == nil)
            Button("Add Server…") { navigator?.sheet = .addServer }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(navigator == nil)
        }

        CommandMenu("Chat") {
            Button("Search Chats") { navigator?.isSearchPresented = true }
                .keyboardShortcut("f", modifiers: .command)
                .disabled(navigator?.workspaceModel == nil)
            Divider()
            Button("Stop") { chat?.stop() }
                .keyboardShortcut(".", modifiers: .command)
                .disabled(chat?.isGenerating != true)
            Button("Regenerate") {
                if let chat, let last = chat.path.last(where: { $0.role == .assistant }) { chat.regenerate(last.id) }
            }
            .keyboardShortcut("r", modifiers: .command)
            .disabled(chat == nil || chat?.isGenerating == true)
            Button("Edit Last Message") {
                if let chat, let last = chat.path.last(where: { $0.role == .user }) { chat.beginEditing(last.id) }
            }
            .keyboardShortcut("e", modifiers: .command)
            .disabled(chat == nil || chat?.isGenerating == true)
            Divider()
            Button("Previous Version") { chat?.switchLastBranch(offset: -1) }
                .keyboardShortcut("[", modifiers: .command)
                .disabled(chat == nil)
            Button("Next Version") { chat?.switchLastBranch(offset: 1) }
                .keyboardShortcut("]", modifiers: .command)
                .disabled(chat == nil)
            Divider()
            Button("Chat Settings") { navigator?.isInspectorPresented.toggle() }
                .keyboardShortcut("i", modifiers: [.command, .option])
                .disabled(chat == nil)
        }

        CommandGroup(after: .toolbar) {
            Button("Bigger Text") { AppModel.shared.settingsStore.increaseTextSize() }
                .keyboardShortcut("+", modifiers: .command)
            Button("Smaller Text") { AppModel.shared.settingsStore.decreaseTextSize() }
                .keyboardShortcut("-", modifiers: .command)
            Button("Actual Size") { AppModel.shared.settingsStore.resetTextSize() }
                .keyboardShortcut("0", modifiers: .command)
        }

        CommandGroup(replacing: .appSettings) {
            Button("Settings…") { navigator?.sheet = .settings }
                .keyboardShortcut(",", modifiers: .command)
        }
    }
}
