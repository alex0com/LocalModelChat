import Foundation
import Testing
@testable import GueeeCore

/// The start of a PNG that is 3 × 2 pixels: enough for `ImageFormat`.
private let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 0x0D, 0x49, 0x48, 0x44, 0x52, 0, 0, 0, 3, 0, 0, 0, 2])

/// A chat where a tool returned a screenshot, then the user asked to see it.
private func screenshotPath(conversation: UUID = UUID()) -> [Message] {
    let user = Message(conversationID: conversation, parentID: nil, role: .user, blocks: [.text("Take a screenshot")])
    let call = ToolCall(id: "call_shot", name: "browser_take_screenshot", arguments: "{}")
    let assistant = Message(conversationID: conversation, parentID: user.id, role: .assistant, blocks: [], toolCalls: [call])
    let tool = Message(conversationID: conversation, parentID: assistant.id, role: .tool, blocks: [.text("[image: image/png]")],
                       toolCallID: "call_shot", toolResult: ToolResult(content: [.text("Took it"), .image(data: png, mimeType: "image/png")]))
    let reply = Message(conversationID: conversation, parentID: tool.id, role: .assistant, blocks: [.text("Done.")])
    let ask = Message(conversationID: conversation, parentID: reply.id, role: .user, blocks: [.text("Show it to me")])
    return [user, assistant, tool, reply, ask]
}

@Suite("Show image tool")
struct ShowImageToolTests {
    @Test func showsTheLatestToolImage() {
        let shown = ShowImageTool.run(arguments: [:], path: screenshotPath())
        #expect(!shown.result.isError)
        #expect(shown.result.textForModel == "Shown to the user: browser_take_screenshot.png.")
        let image = try? #require(shown.images.first)
        #expect(shown.images.count == 1)
        #expect(image?.data == png)
        #expect(image?.pixelWidth == 3)
        #expect(image?.pixelHeight == 2)
        #expect(image.map(ShowImageTool.isShownImage) == true)
    }

    @Test func showsARequestedCallOrReportsMissingImages() {
        let path = screenshotPath()
        #expect(ShowImageTool.run(arguments: ["tool_call_id": "call_shot"], path: path).images.count == 1)
        let unknown = ShowImageTool.run(arguments: ["tool_call_id": "call_other"], path: path)
        #expect(unknown.images.isEmpty)
        #expect(unknown.result.isError)
        let none = ShowImageTool.run(arguments: [:], path: [path[0]])
        #expect(none.result.textForModel == "No earlier tool call returned an image.")
    }

    @Test func shownImagesAreNotNamedAsGenerated() {
        var message = Message(conversationID: UUID(), parentID: nil, role: .assistant, blocks: [.text("Here")])
        message.attachments = ShowImageTool.run(arguments: [:], path: screenshotPath()).images
        #expect(PromptAssembler.assistantText(message) == "Here")
    }

    @Test func engineShowsImagesWithoutAskingPermission() async {
        let store = RecordingStore()
        let delegate = ScriptedDelegate()
        let path = screenshotPath()
        let conversation = Conversation(workspaceID: UUID())
        let engine = ChatEngine(store: store, delegate: delegate, makeProvider: { _, _ in ShowImageProvider() })
        let request = GenerationRequest(
            mode: .reply(parentID: path.last!.id),
            workspaceID: conversation.workspaceID,
            conversation: conversation,
            messages: path,
            connection: .openAICompatible(baseURL: URL(string: "http://192.168.1.20:8080")!),
            apiKey: nil,
            modelID: "stub",
            settings: EffectiveSettings(),
            supportsVision: true,
            tools: [ShowImageTool.definition],
            options: GenerationOptions(titleMode: nil)
        )
        for await _ in await engine.start(request) {}
        #expect(delegate.permissionRequests == 0)
        let caller = store.messages.values.first { $0.role == .assistant && !$0.toolCalls.isEmpty }
        #expect(caller?.toolCalls.first?.status == .completed)
        #expect(caller?.attachments.map(\.name) == ["browser_take_screenshot.png"])
        #expect(store.messages.values.contains { $0.role == .assistant && $0.text == "There it is." })
    }
}

/// Calls `show_image` when the user just spoke, then answers.
private struct ShowImageProvider: InferenceProvider {
    func makeURLRequest(_ request: ChatRequest) throws -> URLRequest { URLRequest(url: URL(string: "http://stub")!) }
    func listModels() async throws -> [RemoteModel] { [] }

    func stream(_ request: ChatRequest) -> AsyncThrowingStream<StreamEvent, Error> {
        let userSpokeLast = request.messages.last?.role == .user && request.messages.last?.content.contains { if case .text("Show it to me") = $0 { true } else { false } } == true
        return AsyncThrowingStream { continuation in
            continuation.yield(.started(completionID: "c1", model: "stub"))
            if userSpokeLast {
                continuation.yield(.toolCallDelta(index: 0, id: "call_show", name: ShowImageTool.name, argumentsFragment: "{}"))
                continuation.yield(.finished(.toolCalls))
            } else {
                continuation.yield(.contentDelta("There it is."))
                continuation.yield(.finished(.stop))
            }
            continuation.finish()
        }
    }
}
