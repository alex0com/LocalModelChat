import GueeeCore
import GueeeTranscript
import Observation
import UIKit

/// Receives transcript row changes (the UIKit transcript view).
@MainActor
protocol TranscriptSink: AnyObject {
    func transcriptDidUpdate(_ update: TranscriptUpdate)
}

/// One open chat: its message tree, the streaming state and the transcript rows.
///
/// Engine events only change in-memory state and mark messages dirty. The transcript's display
/// link calls `flush()` at most once per frame, which rebuilds the rows of the dirty messages and
/// hands the collection view a minimal update.
@MainActor
@Observable
final class ChatController {
    let id: UUID
    @ObservationIgnored weak var workspace: WorkspaceModel?
    private(set) var conversation: Conversation
    @ObservationIgnored private(set) var tree = MessageTree([])
    @ObservationIgnored private(set) var transcript: TranscriptState
    private(set) var isLoaded = false
    private(set) var isGenerating = false
    private(set) var lastError: InferenceError?
    /// Throttled copies for SwiftUI (≈10 Hz).
    private(set) var liveMetrics: GenerationMetrics?
    private(set) var pathMessageCount = 0
    /// Bumped when this chat's settings change (the inspector re-reads them).
    private(set) var settingsRevision = 0

    var draft: Draft {
        didSet { scheduleDraftSave() }
    }
    /// A message typed while the agent runs; sent before its next turn (or after it finishes).
    var pendingSteering: String?
    /// The user message being edited in the composer, if any.
    var editingMessageID: UUID?

    /// Thinking blocks the user expanded or collapsed explicitly (row IDs → expanded).
    var thinkingExpansion: [String: Bool] = [:]
    var expandedTools: Set<String> = []
    var rawOutputMessages: Set<UUID> = []
    var isPinnedToBottom = true

    @ObservationIgnored weak var sink: TranscriptSink? {
        didSet {
            if sink != nil, isLoaded {
                needsFlush = false
                sink?.transcriptDidUpdate(.full)
            }
        }
    }
    @ObservationIgnored private var dirty = Set<UUID>()
    @ObservationIgnored private var streaming = Set<UUID>()
    @ObservationIgnored private(set) var needsFlush = false
    @ObservationIgnored private var flushScheduled = false
    @ObservationIgnored private var lastLiveUpdate: TimeInterval = 0
    @ObservationIgnored private var draftSaveTask: Task<Void, Never>?
    @ObservationIgnored private var generationTask: Task<Void, Never>?

    init(conversation: Conversation, workspace: WorkspaceModel) {
        self.id = conversation.id
        self.conversation = conversation
        self.workspace = workspace
        self.draft = conversation.draft ?? Draft()
        self.transcript = TranscriptState()
        transcript.options = makeOptions()
        Task { await load() }
    }

    private var database: AppDatabase? { workspace?.app.database }
    private var settings: AppSettings { workspace?.app.settings ?? AppSettings() }

    func makeOptions() -> TranscriptOptions {
        let settings = self.settings
        return TranscriptOptions(
            renderUserMarkdown: settings.renderUserMessagesAsMarkdown,
            renderMath: settings.renderMath,
            showStats: settings.showMessageStats,
            imageModel: workspace?.imageModel != nil
        )
    }

    // MARK: Loading

    func load() async {
        let messages = (try? await database?.messages(conversationID: id)) ?? []
        tree = MessageTree(messages)
        // A reply that was streaming when the app was suspended or quit is shown as stopped.
        for message in messages where message.state.isStreaming {
            var stopped = message
            stopped.state = .stopped
            tree.upsert(stopped)
            if let workspaceID = workspace?.workspace.id {
                Task { try? await database?.save(stopped, workspaceID: workspaceID, indexText: false) }
            }
        }
        _ = transcript.load(tree: tree, leafID: conversation.currentLeafID, streaming: streaming)
        pathMessageCount = transcript.path.count
        isLoaded = true
        sink?.transcriptDidUpdate(.full)
    }

    /// Re-renders everything (settings or fonts changed).
    func rebuildTranscript() {
        transcript.options = makeOptions()
        let update = transcript.rebuildAll()
        sink?.transcriptDidUpdate(update)
    }

    func settingsDidChange() {
        settingsRevision += 1
    }

    func loadOlder() -> TranscriptUpdate {
        transcript.loadOlder()
    }

    func conversationChanged(_ updated: Conversation) {
        let leafChanged = updated.currentLeafID != conversation.currentLeafID
        conversation.title = updated.title
        conversation.isPinned = updated.isPinned
        conversation.overrides = updated.overrides
        conversation.tools = updated.tools
        settingsRevision += 1
        if leafChanged {
            conversation.currentLeafID = updated.currentLeafID
            reloadTranscript()
        }
    }

    var currentLeafID: UUID? {
        conversation.currentLeafID ?? transcript.path.last?.id
    }

    var path: [Message] { transcript.path }

    // MARK: Dirty tracking and flushing

    private func markDirty(_ id: UUID) {
        dirty.insert(id)
        needsFlush = true
        scheduleFlushIfIdle()
    }

    /// Without an active display link (nothing streaming), flush on the next run loop turn.
    private func scheduleFlushIfIdle() {
        guard !isGenerating, !flushScheduled else { return }
        flushScheduled = true
        RunLoop.main.perform { [weak self] in
            MainActor.assumeIsolated {
                self?.flushScheduled = false
                self?.flush()
            }
        }
    }

    /// Called by the display link once per frame while streaming.
    func flush() {
        guard needsFlush, isLoaded else { return }
        needsFlush = false
        let changed = dirty.compactMap { tree[$0] }
        dirty.removeAll()
        let update = transcript.update(messages: changed, leafID: conversation.currentLeafID, streaming: streaming)
        pathMessageCount = transcript.path.count
        if !update.isEmpty { sink?.transcriptDidUpdate(update) }
    }

    private func reloadTranscript() {
        _ = transcript.load(tree: tree, leafID: conversation.currentLeafID, streaming: streaming)
        pathMessageCount = transcript.path.count
        sink?.transcriptDidUpdate(.full)
    }

    // MARK: Sending

    var canSend: Bool {
        !draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !draft.attachments.isEmpty
    }

    func send() {
        let text = draft.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let attachments = draft.attachments
        guard !text.isEmpty || !attachments.isEmpty else { return }
        if let editingID = editingMessageID {
            editingMessageID = nil
            draft = Draft()
            editAndResend(editingID, text: text)
            return
        }
        if isGenerating {
            pendingSteering = [pendingSteering, text].compactMap { $0 }.joined(separator: "\n\n")
            draft = Draft()
            return
        }
        guard let workspace else { return }
        draft = Draft()
        var message = Message(conversationID: id, parentID: currentLeafID, role: .user, blocks: text.isEmpty ? [] : [.text(text)], attachments: attachments)
        message.modelID = workspace.workspace.modelID
        tree.upsert(message)
        conversation.currentLeafID = message.id
        conversation.updatedAt = Date()
        conversation.preview = message.preview
        conversation.draft = nil
        if conversation.title == Conversation.untitled, settings.titleMode == .firstLine {
            conversation.title = ConversationTitle.fromFirstLine(text.isEmpty ? (attachments.first?.name ?? "") : text)
        }
        workspace.save(conversation)
        let workspaceID = workspace.workspace.id
        Task { try? await database?.save(message, workspaceID: workspaceID, indexText: true) }
        markDirty(message.id)
        isPinnedToBottom = true
        Haptics.tap()
        startGeneration(.reply(parentID: message.id))
    }

    /// Generates a new answer for the same question (a new branch).
    func regenerate(_ messageID: UUID) {
        guard !isGenerating, let message = tree[messageID], message.role == .assistant, let parent = message.parentID else { return }
        startGeneration(.reply(parentID: parent))
    }

    /// Generates a reply to the last message (after an error, or a reply that was interrupted).
    func retry() {
        guard !isGenerating, let leaf = currentLeafID, let message = tree[leaf] else { return }
        if message.role == .assistant {
            regenerate(leaf)
        } else {
            startGeneration(.reply(parentID: leaf))
        }
    }

    /// Puts a user message into the composer for editing; sending creates a new branch.
    func beginEditing(_ messageID: UUID) {
        guard let message = tree[messageID], message.role == .user else { return }
        editingMessageID = messageID
        draft = Draft(text: message.text, attachments: [])
    }

    func cancelEditing() {
        editingMessageID = nil
        draft = Draft()
    }

    /// Edits a user message as a new branch and asks again.
    func editAndResend(_ messageID: UUID, text: String) {
        guard let original = tree[messageID] else { return }
        resend(original, text: text, attachments: original.attachments)
    }

    /// Changes a text attachment of a user message as a new branch and asks again.
    func editAttachmentAndResend(_ messageID: UUID, attachmentID: UUID, text: String) {
        guard let original = tree[messageID] else { return }
        var attachments = original.attachments
        guard let index = attachments.firstIndex(where: { $0.id == attachmentID }) else { return }
        attachments[index].text = text
        resend(original, text: original.text, attachments: attachments)
    }

    /// Changes a text attachment in place (no new branch).
    func saveAttachmentEdit(_ messageID: UUID, attachmentID: UUID, text: String) {
        guard var message = tree[messageID], let workspace,
              let index = message.attachments.firstIndex(where: { $0.id == attachmentID })
        else { return }
        message.attachments[index].text = text
        message.editedAt = Date()
        tree.upsert(message)
        let workspaceID = workspace.workspace.id
        Task { try? await database?.save(message, workspaceID: workspaceID, indexText: true) }
        markDirty(messageID)
    }

    /// A user message with new text or attachments as a sibling of `original`, then a reply to it.
    private func resend(_ original: Message, text: String, attachments: [Attachment]) {
        guard !isGenerating, original.role == .user, let workspace else { return }
        // Fresh IDs: attachment bytes are stored per attachment ID, and sharing one with the
        // original would move them to this branch (and delete them along with it).
        let copies = attachments.map { attachment in
            var copy = attachment
            copy.id = UUID()
            return copy
        }
        let message = Message(
            conversationID: id,
            parentID: original.parentID,
            role: .user,
            blocks: text.isEmpty ? [] : [.text(text)],
            attachments: copies,
            modelID: workspace.workspace.modelID,
            editedAt: Date()
        )
        tree.upsert(message)
        conversation.currentLeafID = message.id
        conversation.updatedAt = Date()
        workspace.save(conversation)
        let workspaceID = workspace.workspace.id
        Task { try? await database?.save(message, workspaceID: workspaceID, indexText: true) }
        reloadTranscript()
        startGeneration(.reply(parentID: message.id))
    }

    /// Edits a message in place (no new branch). Edited assistant text is used as context later.
    func saveEdit(_ messageID: UUID, text: String) {
        guard var message = tree[messageID], let workspace else { return }
        message.setText(text)
        message.editedAt = Date()
        tree.upsert(message)
        let workspaceID = workspace.workspace.id
        Task { try? await database?.save(message, workspaceID: workspaceID, indexText: true) }
        markDirty(messageID)
    }

    /// Deletes a message and everything after it on its branch.
    func deleteMessage(_ messageID: UUID) {
        guard !isGenerating, let message = tree[messageID], let workspace else { return }
        let removed = tree.remove(subtreeOf: messageID)
        Task { try? await database?.deleteMessages(ids: removed) }
        conversation.currentLeafID = tree.latestLeaf(from: message.parentID) ?? message.parentID
        conversation.updatedAt = Date()
        workspace.save(conversation)
        reloadTranscript()
    }

    func switchBranch(from messageID: UUID, offset: Int) {
        guard !isGenerating, let leaf = tree.leafAfterSwitching(from: messageID, offset: offset), let workspace else { return }
        conversation.currentLeafID = leaf
        workspace.save(conversation)
        reloadTranscript()
        Haptics.tap()
    }

    /// ⌘[ / ⌘]: switch the branch of the last message that has siblings.
    func switchLastBranch(offset: Int) {
        for message in transcript.path.reversed() where tree.siblings(of: message.id).count > 1 {
            switchBranch(from: message.id, offset: offset)
            return
        }
    }

    // MARK: Generation

    private func startGeneration(_ mode: GenerationRequest.Mode) {
        guard let workspace else { return }
        lastError = nil
        isGenerating = true
        BackgroundActivity.shared.begin(id)
        // The model may have changed since the rows were built; only the new reply depends on it.
        let imageModel = workspace.imageModel
        transcript.options.imageModel = imageModel != nil
        let conversationSnapshot = conversation
        let messages = tree.allMessages
        generationTask = Task { [weak self] in
            guard let self else { return }
            let request: GenerationRequest
            do {
                let settings = try workspace.effectiveSettings(for: conversationSnapshot)
                let tools = await workspace.tools(for: conversationSnapshot)
                request = GenerationRequest(
                    mode: mode,
                    workspaceID: workspace.workspace.id,
                    conversation: conversationSnapshot,
                    messages: messages,
                    connection: workspace.connection,
                    apiKey: workspace.apiKey,
                    modelID: workspace.workspace.modelID,
                    settings: settings,
                    supportsVision: workspace.supportsVision,
                    tools: imageModel == nil ? tools : [],
                    options: GenerationOptions(settings: workspace.app.settings, workingDirectory: nil),
                    imageModel: imageModel
                )
            } catch {
                self.isGenerating = false
                self.lastError = InferenceError.invalidRequest(error.localizedDescription)
                BackgroundActivity.shared.end(self.id)
                workspace.app.showError(error.localizedDescription)
                return
            }
            let stream = await workspace.engine.start(request)
            for await event in stream {
                self.handle(event)
            }
        }
    }

    private func handle(_ event: ChatEvent) {
        switch event {
        case .messageAdded(let message):
            tree.upsert(message)
            if message.role == .assistant, message.state == .streaming { streaming.insert(message.id) }
            markDirty(message.id)
        case .streaming(let messageID, let changes):
            guard var message = tree[messageID] else { return }
            for change in changes {
                switch change {
                case .metricsUpdated(let metrics):
                    updateLive(metrics: metrics)
                default:
                    break
                }
                message.apply(change)
            }
            tree.upsert(message)
            markDirty(messageID)
        case .messageUpdated(let message):
            tree.upsert(message)
            if message.state != .streaming {
                streaming.remove(message.id)
            } else {
                streaming.insert(message.id)
            }
            markDirty(message.id)
        case .conversationUpdated(let updated):
            conversation.currentLeafID = updated.currentLeafID
            conversation.updatedAt = updated.updatedAt
            conversation.preview = updated.preview.isEmpty ? conversation.preview : updated.preview
            if conversation.title == Conversation.untitled || updated.title != Conversation.untitled {
                conversation.title = updated.title
            }
            workspace?.update(conversation)
            needsFlush = true
        case .toolPermissionRequested:
            break
        case .toolProgress(let messageID, let callID, let fraction, let text):
            guard var message = tree[messageID], let index = message.toolCalls.firstIndex(where: { $0.id == callID }) else { return }
            message.toolCalls[index].progress = fraction
            message.toolCalls[index].progressMessage = text
            tree.upsert(message)
            markDirty(messageID)
        case .continueRequested:
            break
        case .finished(let error):
            isGenerating = false
            let wasStreaming = streaming
            streaming.removeAll()
            for id in wasStreaming { markDirty(id) }
            if let error, !error.isCancellation {
                lastError = error
                Haptics.error()
            }
            workspace?.cancelPending(conversationID: id)
            needsFlush = true
            scheduleFlushIfIdle()
            let reply = transcript.path.last(where: { $0.role == .assistant })
            BackgroundActivity.shared.end(
                id,
                title: error == nil ? (workspace?.displayName ?? "Reply ready") : "Reply stopped",
                body: error == nil ? String((reply?.text ?? conversation.title).prefix(160)) : error?.localizedDescription
            )
            if let steering = pendingSteering, !steering.isEmpty {
                pendingSteering = nil
                draft = Draft(text: steering)
                send()
            }
        }
    }

    private func updateLive(metrics: GenerationMetrics) {
        let now = ProcessInfo.processInfo.systemUptime
        if now - lastLiveUpdate > 0.1 || liveMetrics == nil {
            lastLiveUpdate = now
            liveMetrics = metrics
        }
    }

    func stop() {
        guard let workspace else { return }
        Task { await workspace.engine.cancel(conversationID: id) }
        workspace.cancelPending(conversationID: id)
    }

    func takeSteeringMessage() -> String? {
        defer { pendingSteering = nil }
        return pendingSteering
    }

    func permissionRequested(_ request: ToolPermissionRequest) {
        markMessageDirty(containingCall: request.call.id)
        needsFlush = true
    }

    func permissionResolved() {
        for message in transcript.path where message.toolCalls.contains(where: { $0.status == .awaitingPermission }) {
            markDirty(message.id)
        }
        needsFlush = true
    }

    private func markMessageDirty(containingCall callID: String) {
        if let messageID = tree.allMessages.last(where: { $0.toolCalls.contains { $0.id == callID } })?.id {
            markDirty(messageID)
        }
    }

    // MARK: Drafts

    private func scheduleDraftSave() {
        guard editingMessageID == nil else { return }
        draftSaveTask?.cancel()
        let draft = self.draft
        draftSaveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled, let self, let workspace = self.workspace else { return }
            self.conversation.draft = draft.isEmpty ? nil : draft
            if var stored = workspace.conversation(self.id) {
                stored.draft = self.conversation.draft
                workspace.update(stored)
                try? await workspace.app.database.save(stored)
            }
        }
    }

    // MARK: Copy

    func message(_ id: UUID) -> Message? { tree[id] }

    func copyText(of messageID: UUID, includeReasoning: Bool) -> String {
        tree[messageID]?.copyText(includeReasoning: includeReasoning) ?? ""
    }

    /// The whole visible conversation as Markdown, for sharing.
    var markdownExport: String {
        var parts = ["# \(conversation.title)"]
        for message in transcript.path where message.role != .tool {
            let speaker = message.role == .user ? "**You**" : "**\(ModelNameFormatter.shortName(message.modelID ?? workspace?.workspace.modelID ?? "Assistant"))**"
            parts.append("\(speaker)\n\n\(message.text)")
        }
        return parts.joined(separator: "\n\n---\n\n")
    }

    /// Context usage for the inspector meter.
    var contextUsage: ContextUsage {
        ContextUsage.estimate(path: transcript.path, contextLength: workspace?.contextLength)
    }

    /// Mean speeds over this chat's answers.
    var averages: (generation: Double?, prompt: Double?, tokens: Int) {
        let metrics = transcript.path.compactMap(\.metrics)
        let generation = metrics.compactMap { $0.generationSpeed?.value }
        let prompt = metrics.compactMap { $0.promptSpeed?.value }
        let tokens = metrics.reduce(0) { $0 + $1.generatedTokens }
        return (
            generation.isEmpty ? nil : generation.reduce(0, +) / Double(generation.count),
            prompt.isEmpty ? nil : prompt.reduce(0, +) / Double(prompt.count),
            tokens
        )
    }
}
