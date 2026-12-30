<p align="center">
  <img src="App/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png" width="160" alt="Local Model Chat icon">
</p>

<h1 align="center">Local Model Chat</h1>

<p align="center">
  <b>Chat with AI models on your iPhone, on your own computer, or in the cloud.</b><br>
  Run open-weight models on the phone with MLX or use Apple's on-device model, or connect to any
  OpenAI-compatible server, OpenAI or Anthropic. No accounts, no analytics.
</p>
<p align="center">
  <b>Public TestFlight beta: coming soon</b><br>
  <sub>Requires iOS / iPadOS 27 · On the Home Screen the app is called <b>LocalModel</b></sub>
</p>
<p align="center">
  <img src="docs/screenshots/on-device.png" width="260" alt="Apple's on-device model writes a haiku, on the iPhone">
  <img src="docs/screenshots/chat.png" width="260" alt="A reply with thinking, math and Python code">
  <img src="docs/screenshots/model-library.png" width="260" alt="The on-device model library with a memory check">
</p>

> **Early version (0.1).** Tested on an iPhone 17 Pro Max and in the iOS Simulator. Formerly
> called GUeeeChat.

## What it does

- **Models on the device.** Download open-weight models from Hugging Face (Qwen3.5, Gemma 4,
  LFM2.5, SmolLM3, Ministral 3, or any mlx-community model) and run them with
  [MLX](https://github.com/ml-explore/mlx-swift-lm), or use Apple's on-device model with no
  download. The library shows which models fit in the memory iOS gives the app. Chats with a
  model on the device never leave it.
- **Models on your servers.** Any OpenAI-compatible server on your network (LM Studio,
  llama.cpp, vLLM, Ollama, mlx-lm…), cloud APIs (OpenAI, Anthropic, OpenRouter), or a server
  reached over a VPN such as Tailscale.
- **A chat made for local models.** Streaming with thinking blocks, Markdown, code, math and
  tables; the model's own thinking switch read from its chat template; speed statistics; edits
  and regenerations kept as branches; settings per chat, per model and per server, with only what
  you set sent.
- **More than text.** Photos and files as attachments for models that understand them, image
  models through the OpenAI Images API, and tools, prompts and resources from MCP servers.
- **Your data stays with you.** No accounts and no analytics. See the
  [privacy policy](docs/PRIVACY.md).

| | | |
|:---:|:---:|:---:|
| <img src="docs/screenshots/models.png" width="240"><br>**Models** on this iPhone and on your servers | <img src="docs/screenshots/on-device.png" width="240"><br>**Apple's on-device model**, no download | <img src="docs/screenshots/model-library.png" width="240"><br>**Model library** with a memory check |
| <img src="docs/screenshots/chat.png" width="240"><br>**Thinking**, math and code | <img src="docs/screenshots/chat-end.png" width="240"><br>Tables and **speed** under each reply | <img src="docs/screenshots/chat-settings.png" width="240"><br>**Chat settings**: model type, template, sampling |
| <img src="docs/screenshots/model-storage.png" width="240"><br>**Model storage** in a folder you choose | <img src="docs/screenshots/settings.png" width="240"><br>**Settings**: servers, chat, tools & MCP | |

<sub>Screenshots from the iOS Simulator (`Tools/readme-screenshots.sh`). The Apple model's reply
is real, but made on the Mac that runs the simulator, so its speed isn't an iPhone's. The server
chat uses the repository's mock server (`Tools/MockServer`).</sub>

## How it works

### Models and chats

- **Servers** hold an address, an API key and server-wide defaults. **On This iPhone** is the
  built-in "server" for models on the device.
- **Models**: each model you open gets its own list of chats and its own settings. There is
  exactly one such workspace per server and model.
- **Chats** stream replies with Markdown, code, math, thinking blocks, tool calls and speed
  statistics. Editing and regenerating keep old versions as branches.

On iPhone, the app is a stack: Models → Chats → Chat. On iPad it's three columns with a settings
column on the right, and each model can open in its own window.

### Models on this device

Under **On This iPhone**, **Get Models…** opens the library:

- **Open-weight models** with [MLX](https://github.com/ml-explore/mlx-swift-lm), downloaded from
  Hugging Face: a suggested list (Qwen3.5 0.8B to 9B, Gemma 4, LFM2.5, SmolLM3, Ministral 3) or
  any mlx-community model ID. Each model shows its size and whether it fits in the memory iOS
  gives the app (about 6 GB on a 12 GB iPhone). Qwen3.5 2B (1.7 GB) is a good start.
- **Apple's on-device model** (Foundation Models), with no download, when Apple Intelligence is on.
- **Storage**: models are kept inside the app, or in a folder you choose in Files (for example
  On My iPhone → Models). A folder keeps them when the app is deleted, can be shared with other
  apps that use the same layout (such as
  [Local Agent Shell](https://github.com/alex0com/LocalAgentShell)), and lists MLX model folders
  you copy in with Finder or AirDrop.

On-device replies stop when the app goes to the background (iOS doesn't let apps use the GPU
there); Continue picks up the reply.

### Servers

Local Model Chat speaks two APIs:

- **OpenAI-compatible** (`/v1/chat/completions`): OpenAI, OpenRouter, and any server that offers
  this API on your network or in the cloud.
- **Anthropic** (`/v1/messages`).

Add a server by its address, for example `192.168.1.20:8000/v1`, the same one other apps use. Your
iPhone or iPad must reach it over the network, so start the server so it listens on the network
(not only on localhost).

Requests carry only what you set: sampling values that aren't set aren't sent, and the server
uses its own defaults. The standard sampling fields are offered, plus `top_k`, `min_p` and
`repetition_penalty`, which most self-hosted servers accept. Anything else can go in Extra JSON.

### Thinking

Reasoning is shown when the server streams it separately (`reasoning_content`, `reasoning`) or
inside common tags (`<think>`, `<seed:think>`, gpt-oss channels…).

Without more information, Thinking offers Off, Low, Medium and High, sent as `reasoning_effort`.
For a model's own switch, give the app its chat template: a Hugging Face model name or link, or
the pasted template. The app renders the template with candidate values to find the variable that
switches thinking (`enable_thinking`, `thinking`, `reasoning_effort`, `thinking_budget`, or
`/think` in the system prompt), the values it accepts, its default, and whether it opens the
reasoning tag itself. Thinking then offers those options and sends them in
`chat_template_kwargs`. Downloaded on-device models get this from their own template.

### Image models

Models served through the **OpenAI Images API** (`/images/generations` and `/images/edits`)
make images instead of text: OpenAI's gpt-image, image models on OpenRouter, and local
OpenAI-compatible image servers. Each message is a prompt and the reply is the image. Attach a
photo to edit it; a follow-up without one edits the last image ("now make it blue").

A model counts as an image model when its server says so in `/v1/models` (capabilities or output
types), or else by its name (gpt-image, DALL·E, Qwen-Image, FLUX, Stable Diffusion, SDXL,
HiDream, Z-Image). **Model Type** in the chat settings overrides the guess. Images open full
screen and can be copied, saved to Photos or Files, shared, or attached for another edit.

### Tools (MCP)

Local Model Chat connects to MCP servers over Streamable HTTP or SSE, lets models call their
tools with your permission, and offers their prompts (`/`) and resources (`@`). It can import the
`mcpServers` JSON used by other apps; servers that run as local programs (stdio) need an HTTP
bridge on iPhone and iPad. Images that tools return can be zoomed, saved and shared.

## Build from source

Requirements:

- A Mac with Xcode 27 or later, for iOS / iPadOS 27
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`) if
  `LocalModelChat.xcodeproj` is missing or after adding, moving or removing source files

```sh
git clone https://github.com/alex0com/LocalModelChat.git
cd LocalModelChat
xcodegen generate          # if LocalModelChat.xcodeproj is missing or stale
open LocalModelChat.xcodeproj
```

Select the **LocalModelChat** scheme and an iPhone or iPad simulator, then press ⌘R. MLX models
need a real device; the simulator offers Apple's on-device model when Apple Intelligence is on
for the Mac.

To run on a device, copy `Config/Local.xcconfig.example` to `Config/Local.xcconfig` and set your
bundle ID and team. Git ignores that file. On-device models need the **Increased Memory Limit**
and **Extended Virtual Addressing** capabilities for your App ID; automatic signing adds them.

From the command line, the MLX package's macros need `-skipMacroValidation`:

```sh
xcodebuild -project LocalModelChat.xcodeproj -scheme LocalModelChat \
  -destination 'platform=iOS Simulator,name=iPhone 18 Pro' \
  -skipPackagePluginValidation -skipMacroValidation build
```

## Tests

The `GueeeKit` package contains the logic and most tests (Swift Testing). They run on macOS and
Linux:

```sh
cd Packages/GueeeKit
swift test
```

`Packages/GueeeLocal` has the on-device code. Its tests run on a Mac with Apple silicon
(`swift test`; `GUEEE_LOCAL_INTEGRATION=1` also downloads Qwen3.5 0.8B and chats with it).

Some tests start the mock servers in `Tools/MockServer` and `Tools/MockMCP` (Python 3). The mock
server also lets you try the app without a model; the iOS Simulator reaches the Mac's `127.0.0.1`:

```sh
python3 Tools/MockServer/mock_server.py --port 8080 --vision --image-model mock-image --tps 80
```

`--image-model` adds an image model to the list: it answers the Images API with solid-color PNGs
(red for new images, blue for edits).

The `LocalModelChatUITests` target walks the app against that mock server: add the server, chat,
thinking, text attachments and the chat settings (`testAddServerChatAndAttachments`), and an image
model: make, edit, view and save images (`testImageModel`). Each test starts from a fresh install,
so uninstall the app before each one. Pass a server address to run the chat flow against a real
server instead:

```sh
xcrun simctl uninstall <simulator-id> local.localmodelchat.app
xcodebuild -project LocalModelChat.xcodeproj -scheme LocalModelChat \
  -destination 'platform=iOS Simulator,id=<simulator-id>' -skipMacroValidation test
# against a real server: prefix with TEST_RUNNER_SERVER_ADDRESS=192.168.1.20:8000/v1
```

## Releases

| Command | What it does |
|---|---|
| `Tools/testflight.sh` | Archives a Release build and uploads it to App Store Connect for TestFlight (build number: date and time) |
| `Tools/testflight.sh --no-upload` | The same, but only exports `build/testflight/LocalModelChat.ipa` |
| `Tools/readme-screenshots.sh` | Retakes the README's screenshots in the iOS Simulator |
| `Tools/screenshot.sh` | Takes screenshots of a connected iPhone or iPad into `docs/screenshots/` |

[docs/TESTFLIGHT.md](docs/TESTFLIGHT.md) lists what App Store Connect asks for before public
testing, with text to paste.

## Project structure

| Folder | Contents |
|---|---|
| `App/` | The iOS app: SwiftUI screens and the UIKit transcript |
| `Packages/GueeeKit/` | Swift package with the app's logic and the tests (macOS and Linux) |
| `Packages/GueeeLocal/` | On-device models: MLX and Apple's model (Apple platforms only) |
| `Config/` | Build settings (`.xcconfig` files) |
| `Tools/` | Release and screenshot scripts, icon script, mock servers |
| `docs/` | Privacy policy, TestFlight guide, screenshots, plans and handoff notes |

The packages keep the app's earlier code name (Gueee).

## Feedback

Bugs and ideas: [open an issue](https://github.com/alex0com/LocalModelChat/issues). TestFlight
testers can also send feedback with screenshots from the TestFlight app.

## Acknowledgements

Local Model Chat's core logic comes from [goooeee](https://github.com/alex0com/goooeee), the macOS
app by the same author. Claude, an AI model from Anthropic, wrote the source code; alex0com
directed the work.

| Package | Use | License |
|---|---|---|
| [MLX Swift](https://github.com/ml-explore/mlx-swift) and [MLX Swift LM](https://github.com/ml-explore/mlx-swift-lm) | Running models on the device | MIT |
| [swift-transformers](https://github.com/huggingface/swift-transformers) | Tokenizers | Apache 2.0 |
| [swift-huggingface](https://github.com/huggingface/swift-huggingface) | Hugging Face client (used by MLX Swift LM) | Apache 2.0 |
| [swift-jinja](https://github.com/huggingface/swift-jinja) | Reading chat templates | Apache 2.0 |
| [GRDB.swift](https://github.com/groue/GRDB.swift) | SQLite database | MIT |
| [swift-markdown](https://github.com/swiftlang/swift-markdown) and [swift-cmark](https://github.com/swiftlang/swift-cmark) | Markdown parser | Apache 2.0, BSD 2-Clause |
| [MCP Swift SDK](https://github.com/modelcontextprotocol/swift-sdk) | MCP client | MIT / Apache 2.0 |
| [EventSource](https://github.com/mattt/eventsource) | Server-sent events | MIT |
| [SwiftMath](https://github.com/mgriebling/SwiftMath) | Math (LaTeX) | MIT |
| [yyjson](https://github.com/ibireme/yyjson) | JSON parsing | MIT |
| Apple's [swift-log](https://github.com/apple/swift-log), [swift-nio](https://github.com/apple/swift-nio), [swift-crypto](https://github.com/apple/swift-crypto), [swift-collections](https://github.com/apple/swift-collections) and related packages | Logging, networking, utilities | Apache 2.0 |

## License

MIT. See [LICENSE](LICENSE).
