import Foundation

/// A tool the app runs itself: shows images from earlier tool results (a browser screenshot, for
/// example) in the chat. Tool images otherwise stay inside the tool call, so the model calls this
/// only when the user asks to see one.
public enum ShowImageTool {
    public static let sourceID = "app"
    public static let name = "show_image"
    /// `Attachment.sourceURI` of a shown image: this prefix and the ID of the tool call that returned it.
    public static let sourcePrefix = "tool-call:"

    public static var definition: ToolDefinition {
        ToolDefinition(
            name: name,
            title: "Show Image",
            description: "Shows the user images that an earlier tool call returned (a screenshot, for example) in the chat. "
                + "The user doesn't see tool images otherwise. Call this only when the user asks to see an image.",
            parameters: [
                "type": "object",
                "properties": [
                    "tool_call_id": [
                        "type": "string",
                        "description": "ID of the tool call whose images to show. Leave out to show the images of the latest tool call that returned any.",
                    ],
                ],
            ],
            sourceKind: .app,
            sourceID: sourceID,
            sourceName: "Local Model Chat",
            readOnlyHint: true
        )
    }

    /// Runs a call: the images to show, taken from the tool results on `path`, and the result for the model.
    public static func run(arguments: JSONValue, path: [Message]) -> (images: [Attachment], result: ToolResult) {
        let requestedID = arguments["tool_call_id"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
        let results = path.filter { $0.role == .tool && !($0.toolResult?.images.isEmpty ?? true) }
        let source: Message?
        if let requestedID {
            source = results.last { $0.toolCallID == requestedID }
        } else {
            source = results.last
        }
        guard let source, let callID = source.toolCallID, let result = source.toolResult else {
            let text = requestedID.map { "Tool call “\($0)” returned no images." } ?? "No earlier tool call returned an image."
            return ([], .text(text, isError: true))
        }
        let toolName = path.lazy.flatMap(\.toolCalls).first { $0.id == callID }?.name ?? "image"
        let images = attachments(from: result, callID: callID, toolName: toolName)
        let names = images.map(\.name).joined(separator: ", ")
        return (images, .text("Shown to the user: \(names)."))
    }

    /// A tool result's images as image attachments, named after the tool.
    public static func attachments(from result: ToolResult, callID: String, toolName: String) -> [Attachment] {
        let images = result.images
        return images.enumerated().map { index, image in
            let size = ImageFormat.pixelSize(of: image.data)
            let suffix = images.count > 1 ? "-\(index + 1)" : ""
            return Attachment(
                kind: .image,
                name: "\(toolName)\(suffix).\(ImageFormat.fileExtension(for: image.mimeType))",
                mimeType: image.mimeType,
                data: image.data,
                sourceURI: sourcePrefix + callID,
                pixelWidth: size?.width,
                pixelHeight: size?.height
            )
        }
    }

    /// Whether an attachment is an image this tool showed.
    public static func isShownImage(_ attachment: Attachment) -> Bool {
        attachment.sourceURI?.hasPrefix(sourcePrefix) == true
    }
}
