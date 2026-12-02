import GameController
import GueeeCore
import GueeeMCP
import PhotosUI
import QuickLook
import SwiftUI
import UniformTypeIdentifiers

/// The message box: text, attachments, tools, thinking, context use, send and stop.
struct ComposerView: View {
    let workspace: WorkspaceModel
    @Bindable var controller: ChatController

    @Environment(AppModel.self) private var app
    @FocusState private var focused: Bool
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var showPhotos = false
    @State private var showCamera = false
    @State private var showFiles = false
    @State private var showPrompts = false
    @State private var showResources = false
    @State private var previousText = ""
    @State private var editingAttachment: Attachment?
    @State private var quickLookURL: URL?
    /// Text moved back from an attachment, which mustn't be taken for a long paste.
    @State private var isMovingText = false

    var body: some View {
        VStack(spacing: 8) {
            if let editing = controller.editingMessageID, controller.message(editing) != nil {
                HStack {
                    Label("Editing your message. Sending makes a new version.", systemImage: "pencil")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Cancel") { controller.cancelEditing() }
                        .font(.footnote)
                }
            }
            if controller.isGenerating, let steering = controller.pendingSteering, !steering.isEmpty {
                Label("Queued: \(steering)", systemImage: "text.badge.plus")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let suggestions = mcpSuggestions, !suggestions.isEmpty {
                SuggestionList(suggestions: suggestions) { pick($0) }
            }
            if !controller.draft.attachments.isEmpty {
                AttachmentChips(
                    attachments: controller.draft.attachments,
                    onOpen: openAttachment,
                    onRemove: { id in controller.draft.attachments.removeAll { $0.id == id } }
                )
            }
            HStack(alignment: .bottom, spacing: 8) {
                addMenu
                TextField(placeholder, text: $controller.draft.text, axis: .vertical)
                    .lineLimit(1...8)
                    .font(app.settingsStore.font(for: .input))
                    .focused($focused)
                    .padding(.vertical, 8)
                    .onKeyPress(keys: [.return], phases: .down) { press in
                        handleReturn(press)
                    }
                    .onChange(of: controller.draft.text) { old, new in
                        convertLongPaste(old: old, new: new)
                    }
                    .accessibilityLabel("Message")
                sendButtons
            }
            HStack(spacing: 10) {
                if workspace.imageModel == nil {
                    thinkingMenu
                    toolsIndicator
                } else {
                    Label("Image model", systemImage: "photo.badge.plus")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                let usage = controller.contextUsage
                if usage.used > 0 || usage.total != nil {
                    Text(contextLabel(usage))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle((usage.fraction ?? 0) > 0.9 ? .orange : .secondary)
                        .accessibilityLabel("Context used: \(contextLabel(usage))")
                }
            }
            .font(.caption)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .padding(.horizontal, 10)
        .padding(.bottom, 6)
        .frame(maxWidth: 860)
        .photosPicker(isPresented: $showPhotos, selection: $photoItems, maxSelectionCount: 10, matching: .images)
        .onChange(of: photoItems) { _, items in loadPhotos(items) }
        .fullScreenCover(isPresented: $showCamera) {
            CameraPicker { image in
                if let attachment = AttachmentLoader.image(from: image, name: "Photo", maxMegapixels: app.settings.maxImageMegapixels) {
                    controller.draft.attachments.append(attachment)
                }
            }
            .ignoresSafeArea()
        }
        .fileImporter(isPresented: $showFiles, allowedContentTypes: AttachmentLoader.importableTypes, allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            addFiles(urls)
        }
        .sheet(item: $editingAttachment) { attachment in
            TextAttachmentEditor(
                attachment: attachment,
                save: { text in updateAttachment(attachment.id) { $0.text = text } },
                moveToMessage: { text in moveToMessage(attachment.id, text: text) }
            )
        }
        .quickLookPreview($quickLookURL)
        .sheet(isPresented: $showPrompts) {
            MCPPromptPicker(workspace: workspace, controller: controller)
        }
        .sheet(isPresented: $showResources) {
            MCPResourcePicker(workspace: workspace, controller: controller)
        }
        .dropDestination(for: Data.self) { items, _ in
            for data in items {
                let type = AttachmentLoader.sniffType(data)
                let name = type == .pdf ? "Document.pdf" : (type == .image ? "Image" : "Dropped text.txt")
                if let attachment = try? AttachmentLoader.load(data: data, name: name, type: type, maxMegapixels: app.settings.maxImageMegapixels, pdfAsImages: app.settings.pdfAsImages) {
                    controller.draft.attachments.append(attachment)
                }
            }
            return !items.isEmpty
        }
    }

    // MARK: Pieces

    private var placeholder: String {
        if let imageModel = workspace.imageModel {
            if controller.isGenerating { return "Next prompt, sent when this image is done…" }
            return imageModel.canEdit ? "Describe an image, or attach one to edit it" : "Describe an image"
        }
        if controller.isGenerating { return "Add a message for the next step…" }
        return "Message \(workspace.displayName)"
    }

    /// Images can be attached: the model sees them, or edits them (image models).
    private var acceptsImages: Bool {
        workspace.imageModel?.canEdit ?? workspace.supportsVision
    }

    /// Sends, unless an image is attached to an image model that can't edit.
    private func send() {
        if let imageModel = workspace.imageModel, !imageModel.canEdit, controller.draft.attachments.contains(where: \.isImage) {
            app.showError("\(workspace.displayName) makes new images but can't edit them. Remove the image to make one from the prompt.")
            return
        }
        controller.send()
    }

    private var addMenu: some View {
        Menu {
            Button("Photo Library", systemImage: "photo.on.rectangle") { showPhotos = true }
                .disabled(!acceptsImages)
            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                Button("Camera", systemImage: "camera") { showCamera = true }
                    .disabled(!acceptsImages)
            }
            Button("Files", systemImage: "folder") { showFiles = true }
            if UIPasteboard.general.hasImages {
                Button("Paste Image", systemImage: "doc.on.clipboard") { pasteImages() }
                    .disabled(!acceptsImages)
            }
            if hasMCP {
                Divider()
                Button("MCP Prompt…", systemImage: "text.bubble") { showPrompts = true }
                Button("MCP Resource…", systemImage: "shippingbox") { showResources = true }
            }
            if let imageModel = workspace.imageModel {
                Section {
                    Text(imageModel.canEdit ? "Attach an image to edit it." : "\(workspace.displayName) makes new images but can't edit them.")
                }
            } else if !workspace.supportsVision {
                Section {
                    Text("\(workspace.displayName) doesn't take images.")
                }
            }
        } label: {
            Image(systemName: "plus")
                .font(.title3.weight(.medium))
                .frame(width: 36, height: 36)
                .contentShape(Circle())
        }
        .accessibilityLabel("Add attachment")
    }

    @ViewBuilder
    private var sendButtons: some View {
        if controller.isGenerating {
            if controller.canSend {
                Button {
                    send()
                } label: {
                    Image(systemName: "text.badge.plus")
                        .font(.title3)
                        .frame(width: 36, height: 36)
                }
                .accessibilityLabel("Queue message for the next step")
            }
            Button {
                controller.stop()
                Haptics.tap()
            } label: {
                Image(systemName: "stop.circle.fill")
                    .font(.system(size: 32))
                    .symbolRenderingMode(.hierarchical)
            }
            .accessibilityLabel("Stop")
        } else {
            Button {
                send()
            } label: {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 32))
                    .symbolRenderingMode(.hierarchical)
            }
            .disabled(!controller.canSend)
            .accessibilityLabel("Send")
        }
    }

    /// The model's thinking choices: its chat template's options, or the standard levels. Hidden
    /// when the template has no switch.
    @ViewBuilder
    private var thinkingMenu: some View {
        let menu = workspace.thinkingMenu
        if !menu.isEmpty {
            let current = menu.contains(controller.conversation.overrides.thinking) ? controller.conversation.overrides.thinking : nil
            let effective = (try? workspace.effectiveSettings(for: controller.conversation))?.thinking
            let modelLevel = effective.flatMap(menu.label(for:))
            let title = modelLevel ?? menu.defaultLabel.map { "Default (\($0))" } ?? "Default"
            Menu {
                Picker("Thinking", selection: Binding(get: { current }, set: { setThinking($0) })) {
                    Text(defaultLabel(menu: menu, current: current, effective: modelLevel)).tag(String?.none)
                    ForEach(menu.items) { item in
                        Text(item.label).tag(String?.some(item.id))
                    }
                }
            } label: {
                Label(title, systemImage: "brain")
                    .foregroundStyle(current == nil ? .secondary : .primary)
            }
            .accessibilityLabel("Thinking: \(title)")
        }
    }

    /// "Model Setting (High)" when this model has a choice, else what the template does by itself.
    private func defaultLabel(menu: ThinkingMenu, current: String?, effective: String?) -> String {
        if current == nil, let effective { return "Model Setting (\(effective))" }
        if let setting = workspace.workspace.overrides.thinking.flatMap(menu.label(for:)) { return "Model Setting (\(setting))" }
        return menu.defaultLabel.map { "Default (\($0))" } ?? "Default"
    }

    @ViewBuilder
    private var toolsIndicator: some View {
        let selection = workspace.toolSelection(for: controller.conversation)
        let count = selection.mcpServerIDs.count
        if count > 0, workspace.supportsTools {
            Label("\(count)", systemImage: "wrench.and.screwdriver")
                .foregroundStyle(.secondary)
                .accessibilityLabel("\(count) tool sources on")
        }
    }

    private var hasMCP: Bool {
        !workspace.toolSelection(for: controller.conversation).mcpServerIDs.isEmpty
    }

    private func contextLabel(_ usage: ContextUsage) -> String {
        if let total = usage.total {
            return "\(MetricsFormatter.compactTokens(usage.used)) / \(MetricsFormatter.compactTokens(total))"
        }
        return MetricsFormatter.compactTokens(usage.used)
    }

    // MARK: Actions

    private func setThinking(_ choice: String?) {
        var conversation = controller.conversation
        conversation.overrides.thinking = choice
        workspace.save(conversation)
        Haptics.tap()
    }

    /// Hardware keyboard Return: sends or inserts a new line, per Settings → Chat.
    private func handleReturn(_ press: KeyPress) -> KeyPress.Result {
        guard GCKeyboard.coalesced != nil else { return .ignored }
        let sendsOnReturn = app.settings.sendKey == .enter
        if sendsOnReturn {
            if press.modifiers.contains(.shift) || press.modifiers.contains(.option) { return .ignored }
            if controller.canSend { send() }
            return .handled
        }
        if press.modifiers.contains(.command) {
            if controller.canSend { send() }
            return .handled
        }
        return .ignored
    }

    /// Long pasted text becomes a text attachment instead of filling the message box.
    private func convertLongPaste(old: String, new: String) {
        if isMovingText {
            isMovingText = false
            return
        }
        let threshold = app.settings.pasteLongTextToFileLength
        guard new.count - old.count >= threshold else { return }
        let prefix = old.commonPrefix(with: new)
        var suffixLength = 0
        let oldRest = old.dropFirst(prefix.count)
        let newRest = new.dropFirst(prefix.count)
        while suffixLength < oldRest.count, oldRest.reversed().dropFirst(suffixLength).first == newRest.reversed().dropFirst(suffixLength).first {
            suffixLength += 1
        }
        let inserted = String(newRest.dropLast(suffixLength))
        guard inserted.count >= threshold else { return }
        controller.draft.text = old
        controller.draft.attachments.append(AttachmentLoader.pastedText(inserted))
        app.showInfo("The pasted text was attached as a file. Tap it to view or edit it.")
    }

    /// Text opens in an editor sheet; images and PDFs open in Quick Look.
    private func openAttachment(_ attachment: Attachment) {
        if AttachmentLoader.isEditableText(attachment) {
            editingAttachment = attachment
            return
        }
        do {
            quickLookURL = try AttachmentLoader.temporaryFile(for: attachment)
        } catch {
            app.showError("Couldn't open “\(attachment.name)”: \(error.localizedDescription)")
        }
    }

    private func updateAttachment(_ id: UUID, _ change: (inout Attachment) -> Void) {
        guard let index = controller.draft.attachments.firstIndex(where: { $0.id == id }) else { return }
        change(&controller.draft.attachments[index])
    }

    /// Puts an attachment's text back into the message box, after anything already typed.
    private func moveToMessage(_ id: UUID, text: String) {
        controller.draft.attachments.removeAll { $0.id == id }
        let draft = controller.draft.text
        isMovingText = !text.isEmpty
        controller.draft.text = draft.isEmpty ? text : draft + (draft.hasSuffix("\n") ? "\n" : "\n\n") + text
        focused = true
    }

    private func loadPhotos(_ items: [PhotosPickerItem]) {
        guard !items.isEmpty else { return }
        let megapixels = app.settings.maxImageMegapixels
        Task {
            for item in items {
                if let data = try? await item.loadTransferable(type: Data.self),
                   let attachment = AttachmentLoader.image(from: data, name: "Photo", maxMegapixels: megapixels) {
                    controller.draft.attachments.append(attachment)
                }
            }
            photoItems = []
        }
    }

    private func addFiles(_ urls: [URL]) {
        for url in urls {
            do {
                let attachment = try AttachmentLoader.load(url: url, maxMegapixels: app.settings.maxImageMegapixels, pdfAsImages: app.settings.pdfAsImages)
                if attachment.kind == .image, !workspace.supportsVision {
                    app.showError("\(workspace.displayName) doesn't take images.")
                    continue
                }
                controller.draft.attachments.append(attachment)
            } catch {
                app.showError(error.localizedDescription)
            }
        }
    }

    private func pasteImages() {
        for image in UIPasteboard.general.images ?? [] {
            if let attachment = AttachmentLoader.image(from: image, name: "Pasted image", maxMegapixels: app.settings.maxImageMegapixels) {
                controller.draft.attachments.append(attachment)
            }
        }
    }

    // MARK: / and @ suggestions

    private var mcpSuggestions: [MCPSuggestion]? {
        let text = controller.draft.text
        guard hasMCP, let token = text.split(separator: " ", omittingEmptySubsequences: false).last, token.count >= 1 else { return nil }
        let selection = workspace.toolSelection(for: controller.conversation).mcpServerIDs
        let states = selection.compactMap { app.mcpStates[$0] }
        if text.hasPrefix("/"), !text.contains(" ") {
            let query = text.dropFirst().lowercased()
            return states.flatMap(\.prompts)
                .filter { query.isEmpty || $0.name.lowercased().contains(query) || $0.displayName.lowercased().contains(query) }
                .prefix(8)
                .map { .prompt($0) }
        }
        if token.hasPrefix("@") {
            let query = token.dropFirst().lowercased()
            return states.flatMap(\.resources)
                .filter { query.isEmpty || $0.name.lowercased().contains(query) || $0.uri.lowercased().contains(query) }
                .prefix(8)
                .map { .resource($0) }
        }
        return nil
    }

    private func pick(_ suggestion: MCPSuggestion) {
        switch suggestion {
        case .prompt(let prompt):
            controller.draft.text = ""
            if prompt.arguments.isEmpty {
                Task {
                    do {
                        let attachments = try await app.mcpHost.getPrompt(prompt, arguments: [:])
                        controller.draft.attachments.append(contentsOf: attachments)
                    } catch {
                        app.showError(error.localizedDescription)
                    }
                }
            } else {
                showPrompts = true
            }
        case .resource(let resource):
            var words = controller.draft.text.split(separator: " ", omittingEmptySubsequences: false)
            if !words.isEmpty { words.removeLast() }
            controller.draft.text = words.joined(separator: " ")
            Task {
                do {
                    let attachment = try await app.mcpHost.readResource(serverID: resource.serverID, uri: resource.uri, name: resource.displayName)
                    controller.draft.attachments.append(attachment)
                } catch {
                    app.showError(error.localizedDescription)
                }
            }
        }
    }
}

enum MCPSuggestion: Identifiable {
    case prompt(MCPPromptInfo)
    case resource(MCPResourceInfo)

    var id: String {
        switch self {
        case .prompt(let prompt): "p/" + prompt.id
        case .resource(let resource): "r/" + resource.id
        }
    }
}

private struct SuggestionList: View {
    let suggestions: [MCPSuggestion]
    let onPick: (MCPSuggestion) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(suggestions) { suggestion in
                Button {
                    onPick(suggestion)
                } label: {
                    HStack {
                        switch suggestion {
                        case .prompt(let prompt):
                            Image(systemName: "text.bubble").foregroundStyle(.tint)
                            Text("/" + prompt.name).font(.callout.monospaced())
                            Text(prompt.serverName).font(.caption).foregroundStyle(.secondary)
                        case .resource(let resource):
                            Image(systemName: "shippingbox").foregroundStyle(.tint)
                            Text(resource.displayName).font(.callout)
                            Text(resource.serverName).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .padding(.vertical, 7)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// Attachments waiting to be sent.
private struct AttachmentChips: View {
    let attachments: [Attachment]
    let onOpen: (Attachment) -> Void
    let onRemove: (UUID) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(attachments) { attachment in
                    HStack(spacing: 6) {
                        chip(attachment)
                        Button {
                            onRemove(attachment.id)
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Remove \(attachment.name)")
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color(.tertiarySystemFill), in: Capsule())
                }
            }
        }
    }

    /// Thumbnail or icon and name; tapping opens the attachment.
    private func chip(_ attachment: Attachment) -> some View {
        HStack(spacing: 6) {
            if let thumbnail = AttachmentLoader.thumbnail(for: attachment, maxSize: 40) {
                Image(uiImage: thumbnail)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 32, height: 32)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            } else {
                Image(systemName: AttachmentLoader.icon(for: attachment.kind))
                    .foregroundStyle(.secondary)
            }
            Text(attachment.name)
                .font(.caption)
                .lineLimit(1)
                .frame(maxWidth: 140, alignment: .leading)
        }
        .contentShape(Rectangle())
        .onTapGesture { onOpen(attachment) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(AttachmentLoader.isEditableText(attachment) ? "Views or edits the text" : "Opens a preview")
    }
}

/// The camera, for a photo to send.
struct CameraPicker: UIViewControllerRepresentable {
    let onImage: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: CameraPicker

        init(_ parent: CameraPicker) {
            self.parent = parent
        }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage { parent.onImage(image) }
            parent.dismiss()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.dismiss()
        }
    }
}
