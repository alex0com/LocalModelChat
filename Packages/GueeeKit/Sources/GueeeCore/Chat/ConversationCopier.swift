import Foundation

/// "Continue with Another Model": copies a conversation's current branch into a new
/// conversation in another workspace. The original conversation is left unchanged.
public enum ConversationCopier {
    public struct Result: Sendable {
        public var conversation: Conversation
        public var messages: [Message]
    }

    /// Builds the copy. Messages get new IDs, parents are re-linked along the copied path, and
    /// messages that were still streaming are marked stopped. Branches other than the current one
    /// aren't copied.
    public static func copy(_ conversation: Conversation, messages: [Message], to workspaceID: UUID, at date: Date = Date()) -> Result {
        let path = MessageTree(messages).path(to: conversation.currentLeafID)
        let newConversationID = UUID()
        var copied: [Message] = []
        var previousID: UUID?
        for (offset, original) in path.enumerated() {
            var message = original
            message.id = UUID()
            message.conversationID = newConversationID
            message.parentID = previousID
            // Keep the original order without clashing timestamps.
            message.createdAt = date.addingTimeInterval(Double(offset) * 0.001)
            if message.state.isStreaming { message.state = .stopped }
            message.attachments = message.attachments.map { attachment in
                var attachment = attachment
                attachment.id = UUID()
                return attachment
            }
            copied.append(message)
            previousID = message.id
        }
        var result = Conversation(
            id: newConversationID,
            workspaceID: workspaceID,
            title: conversation.title,
            currentLeafID: previousID,
            overrides: SettingsOverrides(systemPrompt: conversation.overrides.systemPrompt),
            preview: copied.last?.preview ?? conversation.preview,
            createdAt: date,
            updatedAt: date
        )
        result.isPinned = false
        return Result(conversation: result, messages: copied)
    }
}
