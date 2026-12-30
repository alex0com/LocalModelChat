import GueeeCore
import SwiftUI

/// In-app help: short topics, written for iPhone and iPad.
struct HelpView: View {
    var body: some View {
        List {
            ForEach(HelpTopic.all) { topic in
                NavigationLink {
                    HelpTopicView(topic: topic)
                } label: {
                    Label(topic.title, systemImage: topic.icon)
                }
            }
        }
        .navigationTitle("Help")
    }
}

private struct HelpTopicView: View {
    let topic: HelpTopic

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                ForEach(topic.sections, id: \.heading) { section in
                    VStack(alignment: .leading, spacing: 8) {
                        if !section.heading.isEmpty {
                            Text(section.heading).font(.headline)
                        }
                        ForEach(section.paragraphs, id: \.self) { paragraph in
                            Text(LocalizedStringKey(paragraph))
                                .font(.body)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if !section.code.isEmpty {
                            ForEach(section.code, id: \.self) { line in
                                Text(line)
                                    .font(.callout.monospaced())
                                    .textSelection(.enabled)
                                    .padding(10)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 8))
                            }
                        }
                    }
                }
            }
            .padding()
            .frame(maxWidth: 720, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle(topic.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct HelpTopic: Identifiable {
    struct Section {
        var heading: String
        var paragraphs: [String]
        var code: [String] = []
    }

    var id: String { title }
    var title: String
    var icon: String
    var sections: [Section]

    static let all: [HelpTopic] = [
        HelpTopic(title: "Getting Started", icon: "sparkles", sections: [
            Section(heading: "", paragraphs: [
                "Local Model Chat chats with AI models that run on this iPhone or iPad, on your own computer or server, or in a cloud API.",
            ]),
            Section(heading: "A model on this device", paragraphs: [
                "1. Under **On This iPhone** (or iPad), tap **Get Models…**.",
                "2. Download a model that's marked **Fits**: Qwen3.5 2B (1.7 GB) is a good start, Qwen3.5 0.8B (630 MB) a quick test. Or use **Apple On-Device Model**, which is built in when Apple Intelligence is on.",
                "3. Tap the model to chat. Nothing you write leaves the device.",
            ]),
            Section(heading: "A model on a server", paragraphs: [
                "1. Start an OpenAI-compatible model server on your computer so it listens on the network, or use a cloud API.",
                "2. Tap **Add Server…** and type its address, for example 192.168.1.20:8000/v1. For OpenAI or Anthropic, choose it and enter your API key.",
                "3. Pick a model. It appears under its server in **Models**, with its own chats and settings.",
            ]),
            Section(heading: "Models and chats", paragraphs: [
                "Each model on each server has its own list of chats and its own settings. Opening another model opens that model's list; it doesn't change the model of the chat you're in.",
                "To continue a chat with a different model, long-press the chat or use the title menu and choose **Continue with Another Model…**. The chat is copied; the original stays.",
            ]),
        ]),
        HelpTopic(title: "Models on This Device", icon: "iphone", sections: [
            Section(heading: "", paragraphs: [
                "Models under **On This iPhone** (or iPad) run on the device itself, with no network. Tap **Get Models…** to download one, or use **Apple On-Device Model**, which is built in when Apple Intelligence is on.",
                "Downloaded models are open-weight models converted for MLX, from Hugging Face. The library suggests models that fit this device; you can also enter any mlx-community model ID.",
            ]),
            Section(heading: "Memory", paragraphs: [
                "iOS gives an app only part of the device's memory: about 6 GB on a 12 GB iPhone. A model needs its download size plus room for the chat. The library marks each model **Fits**, **Tight fit** or **Too big**, and the app checks again before loading one.",
                "One model is in memory at a time. Opening another model replaces it. **Free Memory** (in the section menu or the chat settings) unloads it.",
            ]),
            Section(heading: "When you leave the app", paragraphs: [
                "iOS doesn't let apps use the GPU in the background, so a reply from an on-device model stops when you switch apps or lock the screen. Tap **Continue** or **Retry** when you're back.",
                "Downloads continue briefly in the background. If one stops, start it again: finished files are kept.",
            ]),
            Section(heading: "Thinking", paragraphs: [
                "The app reads each downloaded model's chat template to find its thinking switch, so **Thinking** offers the model's own options.",
            ]),
            Section(heading: "Storage and battery", paragraphs: [
                "Models take 1 to 5 GB each and aren't included in backups. Delete them in the library to free space; their chats stay.",
                "Models are kept inside the app unless you tap **Choose Folder…** under **Storage** in the library and pick a folder in Files, such as On My iPhone → Models. New downloads then go there, models in the app can be moved there, and other apps that use the same folder (such as Local Agent Shell) share the models. Model folders copied in with Finder or AirDrop appear too.",
                "Running a model uses a lot of power and can make the device warm. Long chats are slower to start, because the model reads the whole conversation first.",
            ]),
        ]),
        HelpTopic(title: "Reaching Your Server", icon: "wifi", sections: [
            Section(heading: "Same network", paragraphs: [
                "Your iPhone or iPad must be on the same Wi-Fi network as the computer that runs the server, or connected to it through a VPN such as Tailscale.",
                "Servers usually listen only on their own computer at first. Start yours so it listens on the network; most have a host option for this, such as 0.0.0.0. The address to enter is the one other apps use: the computer's IP address, the port, and usually /v1.",
            ]),
            Section(heading: "Still not found?", paragraphs: [
                "• Allow incoming connections in the computer's firewall.",
                "• Check Settings → Privacy & Security → Local Network → LocalModel is on.",
                "• Type the computer's IP address and port, for example 192.168.1.20:8000/v1.",
                "• Use **Test Connection** in the server's settings; each step says what went wrong.",
            ]),
        ]),
        HelpTopic(title: "Chatting", icon: "bubble.left.and.text.bubble.right", sections: [
            Section(heading: "", paragraphs: [
                "Replies stream in as they're written. Thinking appears in a block you can open and close.",
                "Long-press a message for **Copy**, **Select Text**, **Share**, **Edit**, **Regenerate** and more. Editing a question or regenerating an answer keeps the old version: use ‹ › under a message to switch between versions.",
                "The line under each reply shows the speed. Tap it for prompt and generation details.",
                "Tap **+** to attach photos, take a picture, or attach files. Images are only offered when the model understands them.",
                "Long pasted text becomes an attachment. Tap a text attachment, in the message box or in a sent message, to view, copy or edit it; **Send** asks again with the changed text as a new version. Images and PDFs open in Quick Look.",
            ]),
            Section(heading: "When the app is in the background", paragraphs: [
                "A reply keeps streaming for a short time after you leave the app. If iOS stops it, the reply is marked as stopped: tap **Retry**. When a reply finishes in the background, you get a notification.",
            ]),
        ]),
        HelpTopic(title: "Image Models", icon: "photo.badge.plus", sections: [
            Section(heading: "", paragraphs: [
                "Some models make images instead of text. Local Model Chat sends them to **/images/generations** and **/images/edits** (the OpenAI Images API, which OpenAI, OpenRouter and many local servers offer) instead of chat. Add one like any model and chat as usual: each message is a prompt, and each reply is the image.",
            ]),
            Section(heading: "Which models count", paragraphs: [
                "• The server says so: some list a model's capabilities in /v1/models (image generation, image editing, chat). The chat settings then show **Makes Images**.",
                "• Otherwise the name decides: gpt-image, DALL·E, Qwen-Image, FLUX, Stable Diffusion, SDXL, HiDream and Z-Image are image models. Image models have a photo badge in the model list.",
                "• If the app guesses wrong, open the chat settings (ⓘ) and set **Model Type** to Image Model or Chat Model.",
                "Models that draw images inside chat replies (Gemini, OpenRouter's image models) are chat models. Models on this device are always chat models.",
            ]),
            Section(heading: "Making and editing images", paragraphs: [
                "Your message is the prompt. Tap **+** to attach a photo and edit it instead.",
                "With **Follow-ups Edit the Last Image** on (the default), a message without an image edits the last image in the chat, so \"now make it blue\" works. Turn it off in the chat settings to make a new image from every message.",
                "The chat settings' **Image** section sets the size (1024x1024 unless you change it: some servers make 2048×2048 when no size is sent, which is much slower), quality, number of images and seed, for this chat or the model. **Next Request Sends** lists exactly what goes out.",
                "Image servers don't stream: the reply shows **Generating image…** until the image arrives.",
            ]),
            Section(heading: "Your images", paragraphs: [
                "Tap an image to open it full screen; pinch or double-tap to zoom. Long-press it for **Copy Image**, **Save to Photos**, **Save to Files**, **Share…** and **Edit This Image**, which attaches it to your next message.",
                "Images stay in the chat. If you continue the chat with a text model, it sees them by name only.",
                "A server's **Test Connection** makes a small image instead of the chat checks when the chosen model is an image model.",
            ]),
        ]),
        HelpTopic(title: "Settings and Precedence", icon: "slider.horizontal.3", sections: [
            Section(heading: "", paragraphs: [
                "Sampling (temperature, top-p…) and the system prompt can be set for **this chat**, for **this model**, or for the **server**. The first level that has a value wins: chat, model, then server. Values that aren't set anywhere aren't sent, and the server uses its own defaults.",
                "Each value shows where it comes from. Swipe a value to reset it.",
                "Thinking is set for a chat or a model. Without more information it offers Off, Low, Medium and High, sent as reasoning_effort. For the model's own switch, open a chat's settings → **Chat Template** and enter the model's Hugging Face name (for example Qwen/Qwen3-8B) or paste its chat template: the app reads which variable turns thinking on and off and which levels it accepts.",
                "A chat's settings list exactly what the next request sends, thinking fields included.",
            ]),
        ]),
        HelpTopic(title: "Tools and MCP", icon: "wrench.and.screwdriver", sections: [
            Section(heading: "", paragraphs: [
                "MCP servers give models tools (search, files, APIs…), prompts and resources. Add them in Settings → Tools & MCP, then turn them on for a model in its settings (ⓘ in a chat).",
                "The app asks before each tool call: **Allow Once**, **Always Allow This Tool**, **Always Allow This Server**, or **Deny**. Revoke permissions in the model's settings.",
                "iPhone and iPad connect to MCP servers over HTTP. Servers that only run as local programs (stdio) need an HTTP bridge.",
                "Type / in the message box for MCP prompts and @ for resources.",
                "Images that tools return (a browser screenshot, for example) are inside the tool call: tap one to zoom, copy, save or share it. Ask the model to show you an image and it appears in the chat.",
            ]),
        ]),
        HelpTopic(title: "Keyboard Shortcuts", icon: "keyboard", sections: [
            Section(heading: "With a keyboard on iPad", paragraphs: [
                "Hold ⌘ to see all shortcuts.",
                "⌘N new chat · ⌘F search · ⌘. stop · ⌘R regenerate · ⌘E edit last message · ⌘[ / ⌘] previous / next version · ⌥⌘I chat settings · ⌘+ / ⌘− / ⌘0 text size · ⌘, settings.",
                "Return sends and ⇧Return starts a new line (change it in Settings → Chat).",
            ]),
        ]),
        HelpTopic(title: "Data and Privacy", icon: "lock", sections: [
            Section(heading: "", paragraphs: [
                "Chats, servers and settings are stored on this device. API keys and MCP tokens are kept in the Keychain.",
                "Local Model Chat has no accounts and no analytics. Chats with models on this device stay on the device; messages to server models go only to the servers you add. Models are downloaded from Hugging Face.",
                "Deleted chats stay in Recently Deleted for the number of days set in Settings → General.",
            ]),
        ]),
    ]
}
