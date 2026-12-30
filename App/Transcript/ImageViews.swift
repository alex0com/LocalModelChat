import GueeeCore
import GueeeTranscript
import Photos
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Images an image model made: under the reply, at their aspect ratio. Tap to open the viewer;
/// long-press for Copy, Save, Share and Edit.
struct ImagesRow: View {
    let content: ImagesContent
    let messageID: UUID
    let host: TranscriptViewController

    var body: some View {
        let attachments = content.images.compactMap { host.imageAttachment(messageID: messageID, attachmentID: $0.id) }
        if attachments.count == 1, let attachment = attachments.first {
            tile(attachment, maxHeight: 512, fixed: false)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 4)
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(attachments, id: \.id) { attachment in
                        tile(attachment, maxHeight: 260, fixed: true)
                    }
                }
            }
            .scrollClipDisabled()
            .padding(.vertical, 4)
        }
    }

    @ViewBuilder
    private func tile(_ attachment: Attachment, maxHeight: CGFloat, fixed: Bool) -> some View {
        let aspect = CGFloat(attachment.pixelWidth ?? 1) / CGFloat(max(attachment.pixelHeight ?? 1, 1))
        Group {
            if let image = ImageThumbnailCache.image(for: attachment) {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(aspect, contentMode: .fit)
            } else {
                RoundedRectangle(cornerRadius: 12)
                    .fill(Color(.secondarySystemBackground))
                    .aspectRatio(aspect, contentMode: .fit)
                    .overlay { Image(systemName: "photo").foregroundStyle(.secondary) }
            }
        }
        .modifier(TileFrame(aspect: aspect, maxHeight: maxHeight, fixed: fixed))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onTapGesture { host.viewImage(messageID: messageID, attachmentID: attachment.id) }
        .contextMenu {
            ImageMenuButtons(attachment: attachment, canEdit: host.canEditImages, actions: host.imageActions)
        }
        .accessibilityElement()
        .accessibilityLabel("Image \(attachment.name)")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(named: "Open") { host.viewImage(messageID: messageID, attachmentID: attachment.id) }
    }
}

private struct TileFrame: ViewModifier {
    let aspect: CGFloat
    let maxHeight: CGFloat
    let fixed: Bool

    func body(content: Content) -> some View {
        if fixed {
            content.frame(width: maxHeight * aspect, height: maxHeight)
        } else {
            content.frame(maxWidth: maxHeight * aspect, maxHeight: maxHeight)
        }
    }
}

/// What can be done with an image in a chat. The transcript and the viewer share it.
@MainActor
struct ImageActions {
    var copy: (Attachment) -> Void
    var saveToPhotos: (Attachment) -> Void
    var saveToFiles: (Attachment) -> Void
    var share: (Attachment) -> Void
    var edit: (Attachment) -> Void
}

extension ImageActions {
    /// "Edit This Image" is offered for image models that edit.
    static func canEdit(_ workspace: WorkspaceModel) -> Bool {
        workspace.imageModel?.canEdit == true
    }

    static func make(workspace: WorkspaceModel, controller: ChatController, presentation: ChatPresentation) -> ImageActions {
        let app = workspace.app
        return ImageActions(
            copy: { attachment in
                guard let data = attachment.data, let image = UIImage(data: data) else { return }
                UIPasteboard.general.image = image
                Haptics.success()
            },
            saveToPhotos: { attachment in
                Task { @MainActor in
                    do {
                        try await ImageSaving.saveToPhotos(attachment)
                        Haptics.success()
                        app.showInfo("Saved to Photos")
                    } catch {
                        app.showError("Couldn't save “\(attachment.name)”: \(error.localizedDescription)")
                    }
                }
            },
            saveToFiles: { attachment in
                presentation.imageExport = attachment
            },
            share: { attachment in
                do {
                    presentation.shareFileURL = try AttachmentLoader.temporaryFile(for: attachment)
                } catch {
                    app.showError("Couldn't share “\(attachment.name)”: \(error.localizedDescription)")
                }
            },
            edit: { attachment in
                let copy = Attachment(kind: .image, name: attachment.name, mimeType: attachment.mimeType, data: attachment.data,
                                      pixelWidth: attachment.pixelWidth, pixelHeight: attachment.pixelHeight)
                controller.draft.attachments.append(copy)
                Haptics.tap()
            }
        )
    }
}

struct ImageMenuButtons: View {
    let attachment: Attachment
    let canEdit: Bool
    let actions: ImageActions

    var body: some View {
        Button("Copy Image", systemImage: "doc.on.doc") { actions.copy(attachment) }
        Button("Save to Photos", systemImage: "photo.badge.arrow.down") { actions.saveToPhotos(attachment) }
        Button("Save to Files", systemImage: "folder") { actions.saveToFiles(attachment) }
        Button("Share…", systemImage: "square.and.arrow.up") { actions.share(attachment) }
        if canEdit {
            Divider()
            Button("Edit This Image", systemImage: "wand.and.stars") { actions.edit(attachment) }
        }
    }
}

/// Decoded thumbnails of chat images, so streaming and scrolling don't decode them again.
@MainActor
enum ImageThumbnailCache {
    private static let cache: NSCache<NSUUID, UIImage> = {
        let cache = NSCache<NSUUID, UIImage>()
        cache.countLimit = 60
        return cache
    }()

    static func image(for attachment: Attachment) -> UIImage? {
        let key = attachment.id as NSUUID
        if let cached = cache.object(forKey: key) { return cached }
        guard let image = AttachmentLoader.thumbnail(for: attachment, maxSize: 512) else { return nil }
        cache.setObject(image, forKey: key)
        return image
    }
}

// MARK: - Saving

enum ImageSaving {
    enum SaveError: LocalizedError {
        case denied
        case noData

        var errorDescription: String? {
            switch self {
            case .denied: "Local Model Chat isn't allowed to add photos. Turn it on in Settings → Privacy & Security → Photos."
            case .noData: "The image has no data."
            }
        }
    }

    /// Adds the image to the photo library (add-only access).
    static func saveToPhotos(_ attachment: Attachment) async throws {
        guard let data = attachment.data else { throw SaveError.noData }
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { throw SaveError.denied }
        try await PHPhotoLibrary.shared().performChanges {
            let options = PHAssetResourceCreationOptions()
            options.originalFilename = attachment.name
            PHAssetCreationRequest.forAsset().addResource(with: .photo, data: data, options: options)
        }
    }

    static func contentType(of attachment: Attachment) -> UTType {
        UTType(mimeType: attachment.mimeType) ?? .png
    }
}

/// Bytes saved with the Files exporter.
struct DataFileDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.data] }
    var data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

// MARK: - Viewer

/// Full-screen image with pinch and double-tap zoom.
struct ImageViewer: View {
    let attachment: Attachment
    let canEdit: Bool
    let actions: ImageActions

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ZoomableImage(image: attachment.data.flatMap(UIImage.init(data:)))
                .ignoresSafeArea()
                .background(Color.black)
                .accessibilityLabel("Image \(attachment.name)")
                .navigationTitle(attachment.name)
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(.visible, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Done") { dismiss() }
                    }
                    ToolbarItemGroup(placement: .primaryAction) {
                        if let url = try? AttachmentLoader.temporaryFile(for: attachment) {
                            ShareLink(item: url) {
                                Label("Share", systemImage: "square.and.arrow.up")
                            }
                        }
                        Menu {
                            Button("Copy Image", systemImage: "doc.on.doc") { actions.copy(attachment) }
                            Button("Save to Photos", systemImage: "photo.badge.arrow.down") { actions.saveToPhotos(attachment) }
                            Button("Save to Files", systemImage: "folder") {
                                dismiss()
                                actions.saveToFiles(attachment)
                            }
                            if canEdit {
                                Divider()
                                Button("Edit This Image", systemImage: "wand.and.stars") {
                                    dismiss()
                                    actions.edit(attachment)
                                }
                            }
                        } label: {
                            Label("More", systemImage: "ellipsis.circle")
                        }
                    }
                }
        }
    }
}

private struct ZoomableImage: UIViewRepresentable {
    let image: UIImage?

    func makeUIView(context: Context) -> ZoomingImageScrollView {
        ZoomingImageScrollView(image: image)
    }

    func updateUIView(_ view: ZoomingImageScrollView, context: Context) {
        if view.imageView.image !== image { view.imageView.image = image }
    }
}

final class ZoomingImageScrollView: UIScrollView, UIScrollViewDelegate {
    let imageView = UIImageView()

    init(image: UIImage?) {
        super.init(frame: .zero)
        delegate = self
        minimumZoomScale = 1
        maximumZoomScale = 6
        showsHorizontalScrollIndicator = false
        showsVerticalScrollIndicator = false
        contentInsetAdjustmentBehavior = .never
        backgroundColor = .black
        imageView.image = image
        imageView.contentMode = .scaleAspectFit
        addSubview(imageView)
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(doubleTapped(_:)))
        doubleTap.numberOfTapsRequired = 2
        addGestureRecognizer(doubleTap)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if zoomScale == minimumZoomScale {
            imageView.frame = bounds
            contentSize = bounds.size
        }
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }

    @objc private func doubleTapped(_ gesture: UITapGestureRecognizer) {
        if zoomScale > minimumZoomScale {
            setZoomScale(minimumZoomScale, animated: true)
        } else {
            let point = gesture.location(in: imageView)
            let size = CGSize(width: bounds.width / 3, height: bounds.height / 3)
            zoom(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height), animated: true)
        }
    }
}
