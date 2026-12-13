import GueeeCore
import GueeeMarkdown
import GueeeTranscript
import SwiftUI
import UIKit

/// Things the transcript asks the chat screen to present (sheets, previews, exports).
@MainActor
@Observable
final class ChatPresentation {
    struct CodeExport: Identifiable {
        let id = UUID()
        var code: String
        var fileName: String
    }

    var selectTextMessageID: UUID?
    var htmlPreview: String?
    var codeExport: CodeExport?
    var editingAssistantMessageID: UUID?
    var shareText: String?
    var jumpToLatestVisible = false
    /// A sent text attachment, open in the viewer sheet.
    var viewingAttachment: SentAttachment?
    /// An image or PDF attachment written to a file, open in Quick Look.
    var quickLookURL: URL?
    /// An image open in the full-screen viewer.
    var viewingImage: SentAttachment?
    /// An image being saved with the Files exporter.
    var imageExport: Attachment?
    /// A file (an image) in the share sheet.
    var shareFileURL: URL?
}

/// A text attachment of a sent message.
struct SentAttachment: Identifiable {
    var messageID: UUID
    var attachment: Attachment
    var id: UUID { attachment.id }
}

/// The transcript: a collection view with one cell per block (user message, thinking, prose,
/// code, table, tool call, footer). A streaming reply only changes its last cells.
@MainActor
final class TranscriptViewController: UIViewController, TranscriptSink, UICollectionViewDelegate {
    let controller: ChatController
    let workspace: WorkspaceModel
    let presentation: ChatPresentation
    let settingsStore: SettingsStore

    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Int, String>!
    private var rowsByID: [String: TranscriptRow] = [:]
    private var signatures: [String: Int] = [:]
    /// Which cell class each row uses; a row whose class changes is reloaded, not reconfigured.
    private var categories: [String: Int] = [:]
    private(set) var renderer: MarkdownRenderer!
    let highlighter = CodeHighlighter()
    private(set) var theme: TranscriptTheme!
    private var displayLink: CADisplayLink?
    private var lastFlush: CFTimeInterval = 0
    private var isLoadingOlder = false
    private var expandedCode = Set<String>()
    private var settingsRevision = -1
    private var lastWidth: CGFloat = 0

    init(controller: ChatController, workspace: WorkspaceModel, presentation: ChatPresentation, settingsStore: SettingsStore) {
        self.controller = controller
        self.workspace = workspace
        self.presentation = presentation
        self.settingsStore = settingsStore
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    // MARK: View lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        theme = makeTheme()
        renderer = MarkdownRenderer(theme: theme)
        highlighter.onHighlighted = { [weak self] rowID in self?.reconfigure([rowID]) }

        var configuration = UICollectionLayoutListConfiguration(appearance: .plain)
        configuration.showsSeparators = false
        configuration.backgroundColor = .clear
        let layout = UICollectionViewCompositionalLayout.list(using: configuration)
        collectionView = UICollectionView(frame: view.bounds, collectionViewLayout: layout)
        collectionView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        collectionView.backgroundColor = .clear
        collectionView.delegate = self
        collectionView.keyboardDismissMode = .interactive
        collectionView.alwaysBounceVertical = true
        collectionView.selfSizingInvalidation = .enabledIncludingConstraints
        collectionView.contentInset.top = 8
        view.addSubview(collectionView)

        let textRegistration = UICollectionView.CellRegistration<TextBlockCell, String> { [weak self] cell, _, rowID in
            guard let self, let row = self.rowsByID[rowID] else { return }
            switch row.kind {
            case .user(let content):
                cell.configureUser(content, message: self.controller.message(row.messageID), host: self)
            case .thinking(let content):
                cell.configureThinking(content, rowID: rowID, host: self)
            case .markdown(let content):
                let raw = self.controller.rawOutputMessages.contains(row.messageID) ? content.row.plainText : nil
                cell.configureProse(content, rowID: rowID, raw: raw, host: self)
            default:
                break
            }
        }
        let codeRegistration = UICollectionView.CellRegistration<CodeBlockCell, String> { [weak self] cell, _, rowID in
            guard let self, let row = self.rowsByID[rowID], case .markdown(let content) = row.kind else { return }
            cell.configure(content, rowID: rowID, messageID: row.messageID, host: self)
        }
        let hostingRegistration = UICollectionView.CellRegistration<UICollectionViewListCell, String> { [weak self] cell, _, rowID in
            guard let self, let row = self.rowsByID[rowID] else { return }
            cell.backgroundConfiguration = .clear()
            cell.contentConfiguration = UIHostingConfiguration {
                TranscriptRowViews.view(for: row, host: self)
            }
            .margins(.horizontal, TranscriptMetrics.sidePadding)
            .margins(.vertical, 2)
        }
        dataSource = UICollectionViewDiffableDataSource<Int, String>(collectionView: collectionView) { [weak self] collectionView, indexPath, rowID in
            switch self?.rowsByID[rowID]?.kind {
            case .user, .thinking:
                return collectionView.dequeueConfiguredReusableCell(using: textRegistration, for: indexPath, item: rowID)
            case .markdown(let content) where content.row.kind == .code:
                return collectionView.dequeueConfiguredReusableCell(using: codeRegistration, for: indexPath, item: rowID)
            case .markdown(let content) where content.row.kind == .table:
                return collectionView.dequeueConfiguredReusableCell(using: hostingRegistration, for: indexPath, item: rowID)
            case .markdown:
                return collectionView.dequeueConfiguredReusableCell(using: textRegistration, for: indexPath, item: rowID)
            default:
                return collectionView.dequeueConfiguredReusableCell(using: hostingRegistration, for: indexPath, item: rowID)
            }
        }

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (viewController: TranscriptViewController, _: UITraitCollection) in
            viewController.themeChanged()
        }

        NotificationCenter.default.addObserver(forName: .scrollTranscriptToBottom, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self, (note.object as? UUID) == self.controller.id else { return }
                self.scrollToBottom(animated: true)
            }
        }

        controller.sink = self
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if abs(collectionView.bounds.width - lastWidth) > 0.5 {
            lastWidth = collectionView.bounds.width
            reconfigureAll()
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        startDisplayLink()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        stopDisplayLink()
    }

    // MARK: Theme

    private func makeTheme() -> TranscriptTheme {
        TranscriptTheme(store: settingsStore, isDark: traitCollection.userInterfaceStyle == .dark, generation: settingsStore.revision * 2 + (traitCollection.userInterfaceStyle == .dark ? 1 : 0))
    }

    func settingsChanged() {
        guard settingsStore.revision != settingsRevision else { return }
        settingsRevision = settingsStore.revision
        themeChanged()
    }

    private func themeChanged() {
        theme = makeTheme()
        renderer.setTheme(theme)
        highlighter.removeAll()
        controller.rebuildTranscript()
        reconfigureAll()
    }

    // MARK: Display link

    private func startDisplayLink() {
        guard displayLink == nil else { return }
        let link = CADisplayLink(target: DisplayLinkProxy(self), selector: #selector(DisplayLinkProxy.tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
    }

    fileprivate func tick(_ link: CADisplayLink) {
        guard controller.needsFlush else { return }
        // Long replies re-measure their last row on every flush; 30 updates a second is plenty.
        guard link.timestamp - lastFlush >= 1.0 / 31 else { return }
        lastFlush = link.timestamp
        controller.flush()
    }

    // MARK: TranscriptSink

    func transcriptDidUpdate(_ update: TranscriptUpdate) {
        guard isViewLoaded else { return }
        let rows = controller.transcript.rows
        var changed: [String] = []
        var reloaded: [String] = []
        var nextSignatures: [String: Int] = [:]
        var nextCategories: [String: Int] = [:]
        nextSignatures.reserveCapacity(rows.count)
        rowsByID.removeAll(keepingCapacity: true)
        for row in rows {
            rowsByID[row.id] = row
            nextSignatures[row.id] = row.signature
            let category = Self.category(of: row)
            nextCategories[row.id] = category
            if let previous = categories[row.id], previous != category {
                reloaded.append(row.id)
            } else if let previous = signatures[row.id], previous != row.signature {
                changed.append(row.id)
            }
        }
        signatures = nextSignatures
        categories = nextCategories

        let wasAtBottom = isNearBottom
        let previousHeight = collectionView.contentSize.height
        let previousOffset = collectionView.contentOffset.y

        var snapshot = NSDiffableDataSourceSnapshot<Int, String>()
        snapshot.appendSections([0])
        snapshot.appendItems(rows.map(\.id))
        if update.isFullReload {
            dataSource.applySnapshotUsingReloadData(snapshot)
        } else {
            let existing = Set(dataSource.snapshot().itemIdentifiers)
            snapshot.reconfigureItems(changed.filter { existing.contains($0) })
            snapshot.reloadItems(reloaded.filter { existing.contains($0) })
            dataSource.apply(snapshot, animatingDifferences: false)
        }

        if update.prependedCount > 0 {
            collectionView.layoutIfNeeded()
            let delta = collectionView.contentSize.height - previousHeight
            collectionView.contentOffset.y = previousOffset + delta
        } else if controller.isPinnedToBottom {
            let follow = update.isFullReload || ((wasAtBottom || controller.isGenerating) && !settingsStore.settings.disableAutoScroll)
            if follow { scrollToBottom(animated: false) }
        }
    }

    /// 0 = text cell, 1 = code cell, 2 = SwiftUI cell (matches the data source's cell provider).
    private static func category(of row: TranscriptRow) -> Int {
        switch row.kind {
        case .user, .thinking: return 0
        case .markdown(let content):
            switch content.row.kind {
            case .code: return 1
            case .table: return 2
            default: return 0
            }
        default: return 2
        }
    }

    // MARK: Scrolling

    private var isNearBottom: Bool {
        let visibleBottom = collectionView.contentOffset.y + collectionView.bounds.height - collectionView.adjustedContentInset.bottom
        return collectionView.contentSize.height - visibleBottom < 80
    }

    func scrollToBottom(animated: Bool) {
        collectionView.layoutIfNeeded()
        let maxOffset = max(-collectionView.adjustedContentInset.top,
                            collectionView.contentSize.height - collectionView.bounds.height + collectionView.adjustedContentInset.bottom)
        collectionView.setContentOffset(CGPoint(x: 0, y: maxOffset), animated: animated)
        controller.isPinnedToBottom = true
        presentation.jumpToLatestVisible = false
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        if scrollView.isTracking || scrollView.isDecelerating {
            let atBottom = isNearBottom
            if controller.isPinnedToBottom != atBottom { controller.isPinnedToBottom = atBottom }
            let showJump = !atBottom && controller.pathMessageCount > 0
            if presentation.jumpToLatestVisible != showJump { presentation.jumpToLatestVisible = showJump }
        }
        if scrollView.contentOffset.y < 300, controller.transcript.hasOlderMessages, !isLoadingOlder {
            isLoadingOlder = true
            let update = controller.loadOlder()
            transcriptDidUpdate(update)
            isLoadingOlder = false
        }
    }

    // MARK: Cell support

    private func reconfigure(_ ids: [String]) {
        var snapshot = dataSource.snapshot()
        let existing = Set(snapshot.itemIdentifiers)
        let valid = ids.filter { existing.contains($0) }
        guard !valid.isEmpty else { return }
        snapshot.reconfigureItems(valid)
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    private func reconfigureAll() {
        guard dataSource != nil else { return }
        var snapshot = dataSource.snapshot()
        guard !snapshot.itemIdentifiers.isEmpty else { return }
        snapshot.reconfigureItems(snapshot.itemIdentifiers)
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    func rowChanged(_ rowID: String) {
        reconfigure([rowID])
    }

    func isCodeExpanded(_ rowID: String) -> Bool {
        settingsStore.settings.fullHeightCodeBlocks || expandedCode.contains(rowID)
    }

    func toggleCodeExpansion(_ rowID: String) {
        if expandedCode.contains(rowID) { expandedCode.remove(rowID) } else { expandedCode.insert(rowID) }
        reconfigure([rowID])
    }

    func isThinkingExpanded(_ rowID: String, content: ThinkingContent) -> Bool {
        if let explicit = controller.thinkingExpansion[rowID] { return explicit }
        switch settingsStore.settings.thinkingDisplay {
        case .alwaysExpanded: return true
        case .alwaysCollapsed: return false
        case .collapseWhenDone: return content.isStreaming
        }
    }

    func toggleThinking(_ rowID: String, content: ThinkingContent) {
        controller.thinkingExpansion[rowID] = !isThinkingExpanded(rowID, content: content)
        reconfigure([rowID])
    }

    func toggleTool(_ rowID: String) {
        if controller.expandedTools.contains(rowID) { controller.expandedTools.remove(rowID) } else { controller.expandedTools.insert(rowID) }
        reconfigure([rowID])
    }

    func isToolExpanded(_ rowID: String) -> Bool {
        settingsStore.settings.alwaysExpandToolCalls || controller.expandedTools.contains(rowID)
    }

    /// The full markdown text of the block a row belongs to (for "save code as" file names).
    func blockText(messageID: UUID, blockIndex: Int) -> String? {
        guard let message = controller.message(messageID), message.blocks.indices.contains(blockIndex) else { return nil }
        return message.blocks[blockIndex].text
    }

    // MARK: Context menus

    func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath], point: CGPoint) -> UIContextMenuConfiguration? {
        guard let indexPath = indexPaths.first, let rowID = dataSource.itemIdentifier(for: indexPath), let row = rowsByID[rowID] else { return nil }
        switch row.kind {
        case .notice, .images:
            // Images have their own menu (Copy, Save, Share, Edit) on each image.
            return nil
        default:
            break
        }
        let messageID = row.messageID
        return UIContextMenuConfiguration(identifier: rowID as NSString, previewProvider: nil) { [weak self] _ in
            self?.menu(for: messageID, row: row)
        }
    }

    private func menu(for messageID: UUID, row: TranscriptRow) -> UIMenu? {
        guard let message = controller.message(messageID) else { return nil }
        var actions: [UIMenuElement] = []
        let copy = UIAction(title: "Copy", image: UIImage(systemName: "doc.on.doc")) { [weak self] _ in
            UIPasteboard.general.string = self?.controller.copyText(of: messageID, includeReasoning: false)
            Haptics.success()
        }
        actions.append(copy)
        if case .markdown(let content) = row.kind, content.row.kind == .code, let block = content.row.items.first?.block,
           case .codeBlock(_, let code, _) = block {
            actions.append(UIAction(title: "Copy Code", image: UIImage(systemName: "chevron.left.forwardslash.chevron.right")) { _ in
                UIPasteboard.general.string = code
                Haptics.success()
            })
        }
        if message.hasReasoning {
            actions.append(UIAction(title: "Copy with Thinking", image: UIImage(systemName: "brain")) { [weak self] _ in
                UIPasteboard.general.string = self?.controller.copyText(of: messageID, includeReasoning: true)
                Haptics.success()
            })
        }
        actions.append(UIAction(title: "Select Text", image: UIImage(systemName: "selection.pin.in.out")) { [weak self] _ in
            self?.presentation.selectTextMessageID = messageID
        })
        actions.append(UIAction(title: "Share…", image: UIImage(systemName: "square.and.arrow.up")) { [weak self] _ in
            self?.presentation.shareText = self?.controller.copyText(of: messageID, includeReasoning: false)
        })

        var editing: [UIMenuElement] = []
        let generating = controller.isGenerating
        if message.role == .user {
            editing.append(UIAction(title: "Edit", image: UIImage(systemName: "pencil"), attributes: generating ? .disabled : []) { [weak self] _ in
                self?.controller.beginEditing(messageID)
            })
        } else if message.role == .assistant {
            editing.append(UIAction(title: "Regenerate", image: UIImage(systemName: "arrow.clockwise"), attributes: generating ? .disabled : []) { [weak self] _ in
                self?.controller.regenerate(messageID)
            })
            editing.append(UIAction(title: "Edit Reply", image: UIImage(systemName: "pencil"), attributes: generating ? .disabled : []) { [weak self] _ in
                self?.presentation.editingAssistantMessageID = messageID
            })
            if settingsStore.settings.showRawOutputToggle {
                let isRaw = controller.rawOutputMessages.contains(messageID)
                editing.append(UIAction(title: isRaw ? "Show Formatted" : "Show Raw Output", image: UIImage(systemName: "curlybraces")) { [weak self] _ in
                    guard let self else { return }
                    if isRaw { self.controller.rawOutputMessages.remove(messageID) } else { self.controller.rawOutputMessages.insert(messageID) }
                    self.reconfigureAll()
                })
            }
        }
        let branch = controller.tree.branchPosition(of: messageID)
        if branch.count > 1 {
            editing.append(UIAction(title: "Previous Version", image: UIImage(systemName: "chevron.left"), attributes: branch.index == 0 || generating ? .disabled : []) { [weak self] _ in
                self?.controller.switchBranch(from: messageID, offset: -1)
            })
            editing.append(UIAction(title: "Next Version", image: UIImage(systemName: "chevron.right"), attributes: branch.index >= branch.count - 1 || generating ? .disabled : []) { [weak self] _ in
                self?.controller.switchBranch(from: messageID, offset: 1)
            })
        }
        let delete = UIAction(title: "Delete from Here", image: UIImage(systemName: "trash"), attributes: generating ? [.destructive, .disabled] : .destructive) { [weak self] _ in
            self?.controller.deleteMessage(messageID)
        }
        return UIMenu(children: [
            UIMenu(options: .displayInline, children: actions),
            UIMenu(options: .displayInline, children: editing),
            UIMenu(options: .displayInline, children: [delete]),
        ])
    }

    func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool { false }
    func collectionView(_ collectionView: UICollectionView, shouldHighlightItemAt indexPath: IndexPath) -> Bool { false }
}

/// Breaks the retain cycle between CADisplayLink and its target.
private final class DisplayLinkProxy: NSObject {
    weak var target: TranscriptViewController?

    init(_ target: TranscriptViewController) {
        self.target = target
    }

    @objc func tick(_ link: CADisplayLink) {
        MainActor.assumeIsolated { target?.tick(link) }
    }
}

/// SwiftUI wrapper.
struct TranscriptView: UIViewControllerRepresentable {
    let controller: ChatController
    let workspace: WorkspaceModel
    let presentation: ChatPresentation
    @Environment(SettingsStore.self) private var settingsStore

    func makeUIViewController(context: Context) -> TranscriptViewController {
        TranscriptViewController(controller: controller, workspace: workspace, presentation: presentation, settingsStore: settingsStore)
    }

    func updateUIViewController(_ viewController: TranscriptViewController, context: Context) {
        _ = settingsStore.revision
        viewController.settingsChanged()
    }
}

// MARK: - Attachments

extension TranscriptViewController {
    /// Text opens in the viewer sheet; images and PDFs open in Quick Look.
    func openAttachment(messageID: UUID, attachmentID: UUID) {
        guard let attachment = attachment(messageID: messageID, attachmentID: attachmentID) else { return }
        if AttachmentLoader.isEditableText(attachment) {
            presentation.viewingAttachment = SentAttachment(messageID: messageID, attachment: attachment)
        } else {
            do {
                presentation.quickLookURL = try AttachmentLoader.temporaryFile(for: attachment)
            } catch {
                workspace.app.showError("Couldn't open “\(attachment.name)”: \(error.localizedDescription)")
            }
        }
    }

    /// Long-press menu for an attachment tile.
    func attachmentMenu(messageID: UUID, attachmentID: UUID) -> [UIMenuElement] {
        guard let attachment = attachment(messageID: messageID, attachmentID: attachmentID) else { return [] }
        let editable = AttachmentLoader.isEditableText(attachment)
        var actions: [UIMenuElement] = [
            UIAction(title: editable ? "View and Edit" : "Open", image: UIImage(systemName: editable ? "pencil" : "eye")) { [weak self] _ in
                self?.openAttachment(messageID: messageID, attachmentID: attachmentID)
            },
        ]
        if let text = attachment.text, !text.isEmpty {
            actions.append(UIAction(title: "Copy Text", image: UIImage(systemName: "doc.on.doc")) { _ in
                UIPasteboard.general.string = text
                Haptics.success()
            })
        }
        if attachment.kind == .image, attachment.data != nil {
            let images = imageActions
            actions += [
                UIAction(title: "Copy Image", image: UIImage(systemName: "doc.on.doc")) { _ in images.copy(attachment) },
                UIAction(title: "Save to Photos", image: UIImage(systemName: "photo.badge.arrow.down")) { _ in images.saveToPhotos(attachment) },
                UIAction(title: "Save to Files", image: UIImage(systemName: "folder")) { _ in images.saveToFiles(attachment) },
                UIAction(title: "Share…", image: UIImage(systemName: "square.and.arrow.up")) { _ in images.share(attachment) },
            ]
            if canEditImages {
                actions.append(UIAction(title: "Edit This Image", image: UIImage(systemName: "wand.and.stars")) { _ in images.edit(attachment) })
            }
        }
        return actions
    }

    // MARK: Images

    func imageAttachment(messageID: UUID, attachmentID: UUID) -> Attachment? {
        attachment(messageID: messageID, attachmentID: attachmentID).flatMap { $0.isImage ? $0 : nil }
    }

    func viewImage(messageID: UUID, attachmentID: UUID) {
        guard let image = imageAttachment(messageID: messageID, attachmentID: attachmentID) else { return }
        presentation.viewingImage = SentAttachment(messageID: messageID, attachment: image)
    }

    /// Opens an image from a tool result in the full-screen viewer (zoom, copy, save, share).
    func viewToolImage(_ result: ToolResult, index: Int, call: ToolCall, messageID: UUID) {
        let images = ShowImageTool.attachments(from: result, callID: call.id, toolName: call.name)
        guard images.indices.contains(index) else { return }
        presentation.viewingImage = SentAttachment(messageID: messageID, attachment: images[index])
    }

    /// The model edits images (image models only): "Edit This Image" attaches one to the message box.
    var canEditImages: Bool { ImageActions.canEdit(workspace) }

    var imageActions: ImageActions {
        ImageActions.make(workspace: workspace, controller: controller, presentation: presentation)
    }

    private func attachment(messageID: UUID, attachmentID: UUID) -> Attachment? {
        controller.message(messageID)?.attachments.first { $0.id == attachmentID }
    }
}
