import GueeeCore
import ImageIO
import PDFKit
import UIKit
import UniformTypeIdentifiers

enum AttachmentError: LocalizedError {
    case unreadable(String)
    case unsupported(String)
    case tooLarge(String)

    var errorDescription: String? {
        switch self {
        case .unreadable(let name): "Couldn't read “\(name)”."
        case .unsupported(let name): "“\(name)” isn't an image, PDF or text file."
        case .tooLarge(let name): "“\(name)” is too large to attach."
        }
    }
}

/// Turns files, photos, camera shots and pasted content into attachments (images downscaled,
/// PDFs extracted).
enum AttachmentLoader {
    static let maxTextBytes = 4 * 1024 * 1024

    /// Reads a file picked in Files. Security-scoped URLs are opened and closed here.
    static func load(url: URL, maxMegapixels: Double, pdfAsImages: Bool) throws -> Attachment {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let name = url.lastPathComponent
        guard let data = try? Data(contentsOf: url) else { throw AttachmentError.unreadable(name) }
        let type = UTType(filenameExtension: url.pathExtension) ?? .data
        return try load(data: data, name: name, type: type, maxMegapixels: maxMegapixels, pdfAsImages: pdfAsImages)
    }

    static func load(data: Data, name: String, type: UTType, maxMegapixels: Double, pdfAsImages: Bool) throws -> Attachment {
        if type.conforms(to: .image) {
            guard let attachment = image(from: data, name: name, maxMegapixels: maxMegapixels) else { throw AttachmentError.unreadable(name) }
            return attachment
        }
        if type.conforms(to: .pdf) {
            return pdf(from: data, name: name, renderPages: pdfAsImages)
        }
        if data.count > maxTextBytes { throw AttachmentError.tooLarge(name) }
        if let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1), !text.contains("\0") {
            return Attachment(kind: .text, name: name, mimeType: type.preferredMIMEType ?? "text/plain", text: text)
        }
        throw AttachmentError.unsupported(name)
    }

    /// Downscales to `maxMegapixels` (0 = keep size) and re-encodes as JPEG, or PNG when the image has alpha.
    static func image(from data: Data, name: String, maxMegapixels: Double) -> Attachment? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        else { return nil }
        let width = (properties[kCGImagePropertyPixelWidth] as? Int) ?? 0
        let height = (properties[kCGImagePropertyPixelHeight] as? Int) ?? 0
        let hasAlpha = (properties[kCGImagePropertyHasAlpha] as? Bool) ?? false
        var maxDimension = max(width, height)
        if maxMegapixels > 0, width > 0, height > 0 {
            let pixels = Double(width * height)
            let limit = maxMegapixels * 1_000_000
            if pixels > limit {
                maxDimension = Int(Double(max(width, height)) * (limit / pixels).squareRoot())
            }
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(maxDimension, 1),
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let type: UTType = hasAlpha ? .png : .jpeg
        guard let encoded = encode(image, type: type) else { return nil }
        let baseName = (name as NSString).deletingPathExtension
        return Attachment(
            kind: .image,
            name: (baseName.isEmpty ? "Image" : baseName) + (hasAlpha ? ".png" : ".jpg"),
            mimeType: hasAlpha ? "image/png" : "image/jpeg",
            data: encoded,
            pixelWidth: image.width,
            pixelHeight: image.height
        )
    }

    static func image(from uiImage: UIImage, name: String, maxMegapixels: Double) -> Attachment? {
        guard let data = uiImage.jpegData(compressionQuality: 0.92) else { return nil }
        return image(from: data, name: name, maxMegapixels: maxMegapixels)
    }

    static func encode(_ image: CGImage, type: UTType, quality: Double = 0.85) -> Data? {
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, type.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }

    static func pdf(from data: Data, name: String, renderPages: Bool, maxPages: Int = 20) -> Attachment {
        let document = PDFDocument(data: data)
        let text = document?.string ?? ""
        var pages: [Data]?
        if renderPages, let document {
            pages = (0..<min(document.pageCount, maxPages)).compactMap { index in
                guard let page = document.page(at: index) else { return nil }
                let image = page.thumbnail(of: CGSize(width: 1400, height: 1400), for: .mediaBox)
                return image.cgImage.flatMap { encode($0, type: .png) }
            }
        }
        return Attachment(kind: .pdf, name: name, mimeType: "application/pdf", data: data, text: text, pageImages: pages)
    }

    /// Guesses the type of dropped or pasted bytes.
    static func sniffType(_ data: Data) -> UTType {
        if data.starts(with: Array("%PDF".utf8)) { return .pdf }
        if let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0 { return .image }
        return .plainText
    }

    /// Long pasted text becomes a text attachment.
    static func pastedText(_ text: String) -> Attachment {
        Attachment(kind: .text, name: "Pasted text.txt", mimeType: "text/plain", text: text)
    }

    /// Text that can be viewed and edited in place: pasted text, text files and MCP text (not PDFs or images).
    static func isEditableText(_ attachment: Attachment) -> Bool {
        attachment.data == nil && attachment.text != nil
    }

    /// Writes an attachment to a temporary file, for Quick Look.
    static func temporaryFile(for attachment: Attachment) throws -> URL? {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("attachments", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let safeName = attachment.name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        let url = directory.appendingPathComponent("\(attachment.id.uuidString.prefix(8))-\(safeName)")
        if let data = attachment.data {
            try data.write(to: url, options: .atomic)
        } else if let text = attachment.text {
            try text.write(to: url, atomically: true, encoding: .utf8)
        } else {
            return nil
        }
        return url
    }

    static func thumbnail(for attachment: Attachment, maxSize: CGFloat = 160) -> UIImage? {
        guard attachment.kind == .image || attachment.mimeType.hasPrefix("image/"), let data = attachment.data,
              let source = CGImageSourceCreateWithData(data as CFData, nil)
        else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxSize * 3,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: image, scale: 3, orientation: .up)
    }

    static func icon(for kind: AttachmentKind) -> String {
        switch kind {
        case .image: "photo"
        case .pdf: "doc.richtext"
        case .text: "doc.text"
        case .mcpResource: "shippingbox"
        case .mcpPrompt: "text.bubble"
        }
    }

    /// Types accepted by the Files picker.
    static let importableTypes: [UTType] = [.image, .pdf, .plainText, .text, .sourceCode, .json, .commaSeparatedText, .data]
}
