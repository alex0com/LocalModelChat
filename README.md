<p align="center">
  <img src="App/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png" width="160" alt="GUeeeChat icon">
</p>

# GUeeeChat

GUeeeChat is a chat app for iPhone and iPad that talks to large language models (LLMs) running on
a server: your Mac or PC, another machine on your network, or a cloud API. It doesn't run models
itself.

> **Early version.** The app runs in the iOS 27 Simulator and on devices with a development
> build. See [docs/HANDOFF.md](docs/HANDOFF.md).

## How it's organized

- **Servers** hold an address, an API key and server-wide defaults.
- **Models**: each model you open on a server gets its own list of chats and its own settings.
  There is exactly one such workspace per server and model.
- **Chats** stream replies with Markdown, code, math, thinking blocks, tool calls and speed
  statistics. Editing and regenerating keep old versions as branches.

On iPhone, the app is a stack: Models → Chats → Chat. On iPad it's three columns with a settings
column on the right, and each model can open in its own window.

## Servers

GUeeeChat speaks two APIs:

- **OpenAI-compatible** (`/v1/chat/completions`): OpenAI, and any server that offers this API on
  your network or in the cloud.
- **Anthropic** (`/v1/messages`).

Add a server by its address, for example `192.168.1.20:8000/v1`, the same one other apps use. Your
iPhone or iPad must reach it over the network, so start the server so it listens on the network
(not only on localhost).

Requests carry only what you set: sampling values that aren't set aren't sent, and the server
uses its own defaults. The standard sampling fields are offered, plus `top_k`, `min_p` and
`repetition_penalty`, which most self-hosted servers accept. Anything else can go in Extra JSON.

## Thinking

Reasoning is shown when the server streams it separately (`reasoning_content`, `reasoning`) or
inside common tags (`<think>`, `<seed:think>`, gpt-oss channels…).

Without more information, Thinking offers Off, Low, Medium and High, sent as `reasoning_effort`.
For a model's own switch, give the app its chat template: a Hugging Face model name or link, or
the pasted template. The app renders the template with candidate values to find the variable that
switches thinking (`enable_thinking`, `thinking`, `reasoning_effort`, `thinking_budget`, or
`/think` in the system prompt), the values it accepts, its default, and whether it opens the
reasoning tag itself. Thinking then offers those options and sends them in
`chat_template_kwargs`. Nothing else is taken from the template.

## Image models

Models served through the **OpenAI Images API** (`/images/generations` and `/images/edits`)
make images instead of text: OpenAI's gpt-image, image models on OpenRouter, and local
OpenAI-compatible image servers. Each message is a prompt and the reply is the image. Attach a
photo to edit it; a follow-up without one edits the last image ("now make it blue").

A model counts as an image model when its server says so in `/v1/models` (capabilities or output
types), or else by its name (gpt-image, DALL·E, Qwen-Image, FLUX, Stable Diffusion, SDXL,
HiDream, Z-Image). **Model Type** in the chat settings overrides the guess. The chat settings set
size, quality, number of images and seed for a chat or a model. Images open full screen and can be
copied, saved to Photos or Files, shared, or attached for another edit.

## Models on this device

GUeeeChat can also run models on the iPhone or iPad itself, under **On This iPhone**:

- **Open-weight models** with [MLX](https://github.com/ml-explore/mlx-swift-lm), downloaded from
  Hugging Face: a suggested list (Qwen3.5, Gemma 4, LFM2.5, SmolLM3, Ministral 3) or any
  mlx-community model ID. The library shows each model's size and whether it fits in the memory
  iOS gives the app (about 6 GB on a 12 GB iPhone).
- **Apple's on-device model** (Foundation Models), with no download, when Apple Intelligence is on.

On-device replies stop when the app goes to the background (iOS doesn't let apps use the GPU
there); Continue picks up the reply.

## Tools (MCP)

GUeeeChat connects to MCP servers over Streamable HTTP or SSE, lets models call their tools with
your permission, and offers their prompts (`/`) and resources (`@`). It can import the
`mcpServers` JSON used by other apps; servers that run as local programs (stdio) can't run on
iPhone or iPad.

## Requirements

- iOS / iPadOS 27 or later
- Xcode 27 or later on a Mac
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) if `GUeeeChat.xcodeproj` is missing or after
  adding, moving or removing source files

## Build

```sh
git clone https://github.com/alex0com/gueee.git
cd gueee
xcodegen generate          # if GUeeeChat.xcodeproj is missing or stale
open GUeeeChat.xcodeproj
```

Select the **GUeeeChat** scheme and an iPhone or iPad simulator, then press ⌘R.

To run on a device, copy `Config/Local.xcconfig.example` to `Config/Local.xcconfig` and set your
bundle ID and team. Git ignores that file.

## Tests

The `GueeeKit` package contains the logic and the tests (Swift Testing). They run on macOS and
Linux:

```sh
cd Packages/GueeeKit
swift test
```

Some tests start the mock servers in `Tools/MockServer` and `Tools/MockMCP` (Python 3). The mock
server also lets you try the app without a model; the iOS Simulator reaches the Mac's `127.0.0.1`:

```sh
python3 Tools/MockServer/mock_server.py --port 8080 --vision --image-model mock-image --tps 80
```

`--image-model` adds an image model to the list: it answers the Images API with solid-color PNGs
(red for new images, blue for edits).

The `GUeeeChatUITests` target walks the app against that mock server: add the server, chat,
thinking, text attachments and the chat settings (`testAddServerChatAndAttachments`), and an image
model: make, edit, view and save images (`testImageModel`). Each test starts from a fresh install,
so uninstall the app before each one. Pass a server address to run the chat flow against a real
server instead:

```sh
xcrun simctl uninstall <simulator-id> local.gueee.GUeeeChat
xcodebuild -project GUeeeChat.xcodeproj -scheme GUeeeChat \
  -destination 'platform=iOS Simulator,id=<simulator-id>' test
# against a real server: prefix with TEST_RUNNER_SERVER_ADDRESS=192.168.1.20:8000/v1
```

## Project structure

| Folder | Contents |
|---|---|
| `App/` | The iOS app: SwiftUI screens and the UIKit transcript |
| `Packages/GueeeKit/` | Swift package with the app's logic and the tests (macOS and Linux) |
| `Packages/GueeeLocal/` | On-device models: MLX and Apple's model (Apple platforms only) |
| `Config/` | Build settings (`.xcconfig` files) |
| `Tools/` | Icon script, mock servers |
| `docs/` | Plans (`PLAN.md`, `ON-DEVICE-PLAN.md`, `IMAGE-MODELS-PLAN.md`) and handoff notes (`HANDOFF.md`) |

## Acknowledgements

GUeeeChat's core logic comes from [goooeee](https://github.com/alex0com/goooeee), the macOS app by
the same author. Claude, an AI model from Anthropic, wrote the source code; alex0com directed the
work.

| Package | Use | License |
|---|---|---|
| [GRDB.swift](https://github.com/groue/GRDB.swift) | SQLite database | MIT |
| [swift-markdown](https://github.com/swiftlang/swift-markdown) | Markdown parser | Apache 2.0 |
| [MCP Swift SDK](https://github.com/modelcontextprotocol/swift-sdk) | MCP client | MIT / Apache 2.0 |
| [swift-jinja](https://github.com/huggingface/swift-jinja) | Reading chat templates | Apache 2.0 |
| [SwiftMath](https://github.com/mgriebling/SwiftMath) | Math (LaTeX) | MIT |
| [swift-log](https://github.com/apple/swift-log) | Log messages | Apache 2.0 |
| [mlx-swift-lm](https://github.com/ml-explore/mlx-swift-lm) | Running models on the device | MIT |
| [swift-huggingface](https://github.com/huggingface/swift-huggingface) | Hugging Face client (used by mlx-swift-lm) | Apache 2.0 |
| [swift-transformers](https://github.com/huggingface/swift-transformers) | Tokenizers | Apache 2.0 |

## License

MIT. See [LICENSE](LICENSE).
