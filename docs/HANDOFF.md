# Handoff

Local Model Chat (then called GUeeeChat) was written in a Linux container and first built on a
Mac (macOS 27.2, Xcode 27.2, iOS 27.2 SDK) on 2026-11-30. This page lists what's verified, what
isn't, and what's next.

## What's verified

**Package.** `Packages/GueeeKit` builds and passes its tests on macOS (Swift 6 language mode,
complete concurrency checking): **160 tests in 26 suites** at the first Mac build; 171 on Linux
after the on-device work (below).

| Module | Origin | Covered by tests |
|---|---|---|
| `GueeeCore` | goooeee's `GoooeeeCore`, reduced | OpenAI-compatible and Anthropic request building, SSE parsing of each server's stream style, reasoning splitting at every chunk boundary, thinking from chat templates (13 real templates), template download sources, metrics, settings resolution, curl rendering, connection tester, persistence with full-text search, chat engine and agentic loop, one workspace per (server, model), remove/recover, server delete cascade, Continue with Another Model, data saved by earlier builds |
| `GueeeMCP` | goooeee's `GoooeeeMCP` | Tools, progress, prompts, resources, reconnects, malformed output, timeouts (tests use the stdio mock server, which only runs on macOS/Linux) |
| `GueeeMarkdown` | unchanged | Incremental markdown, math protection, highlighter, code file names |
| `GueeeTranscript` | unchanged | Row building, signatures, paging, diffs |

**App.** Builds for the iOS 27.2 Simulator and for devices with no errors or warnings. The
`LocalModelChatUITests` smoke test passes on iPhone 18 Pro and iPad Pro 11-inch (M5) simulators
against the mock server: add a server by address → streamed Markdown reply → thinking → long
paste becomes a text attachment → attachment editor → chat settings ("Next Request Sends") →
Thinking Off sent as `reasoning_effort` → paste a chat template → its Off/On options sent as
`chat_template_kwargs.enable_thinking`. `testRealServer` passes against an OpenAI-compatible
server on the LAN.

## The server model

- **Two APIs**: OpenAI-compatible (`APIStyle.openAIChat`, also OpenAI itself) and Anthropic.
  There are no engine types, no engine detection and no network scanning. OpenAI's own API
  (`api.openai.com`) gets `max_completion_tokens` and no `reasoning_content` in messages.
- **Model list**: `GET /v1/models` only. Context length and image support come from the list when
  a server includes them (`max_model_len`, `context_length`, `architecture.input_modalities`,
  `capabilities.image`); otherwise the server's Images and Tools settings decide (unknown = yes).
- **Sampling**: standard fields plus `top_k`, `min_p`, `repetition_penalty`. Chat → model →
  server; anything unset isn't sent.
- **Thinking**: `TemplateThinking` on the workspace, from `ThinkingTemplateAnalyzer`
  (swift-jinja renders the template; only thinking is read from it). Without one, the standard
  levels go out as `reasoning_effort`. `ThinkingRequest` builds the fields; `ReasoningSplitter`
  detects common tags and uses the template's tag when it opens it in the prompt.
- **Removed**: model profiles (tables dropped by migration `v2-no-model-profiles`), llama.cpp
  extras (`/props`, `/health`, router loading, server tools, prompt progress, Stop Thinking,
  Continue via `continue_final_message`), LAN discovery, Settings → Model Profiles.

## Synced with goooeee

Ported from goooeee `main` up to `4f07943` (2026-11-24), then redesigned as above: goooeee's
profiles and engine presets don't apply. What still comes from goooeee: the chat engine and
agentic loop, MCP, Markdown, transcript rows, text attachment viewing and editing, and code
editors that keep straight quotes.

Later goooeee MCP fixes ported: `615c9c0` (2026-12-12), answering server pings and refreshing
tool lists outside the SDK's receive loop, so Playwright MCP no longer hangs on its first call.

### What changed in the package compared with goooeee

- **One workspace per (connection, model)**: `Workspace` has no name, window or terminal state; its
  `modelID` is required and never changes. The database enforces `UNIQUE(connectionID, modelID)`.
  New API: `openWorkspace(connectionID:modelID:)`, `unlistWorkspace(id:)`, `conversationCounts()`,
  `allDeletedConversations()`, `saveWorkspaceOrder(_:)`. Recovering a chat re-lists its workspace.
  Deleting a connection deletes its workspaces and chats.
- **swift-jinja is used only to analyze templates**; prompts are never rendered on the device.
- **stdio MCP** stays in the package (`#if os(macOS) || os(Linux)`) only so the tests can run the
  mock MCP server. On iOS, connecting a stdio server throws `MCPConnectionError.stdioUnsupported`,
  and the app's import skips stdio entries.
- **`ConversationCopier`** (Continue with Another Model) is new.
- The package declares `.iOS(.v26)` because swift-tools 6.2 has no `.v27`; the app target is iOS 27.

## Fixed on the Mac

- On iPhone, the hidden inspector's title ("Settings") and Done button replaced the chat's. The
  inspector is now a sheet in compact width and only has content while open on iPad.
- The first chat opened from Add Server lost its title after the first message: the chat was
  pushed while the sheet was still closing. Sheets that navigate now do it after they close
  (`Navigator.dismissSheet(then:)`).
- Capability badges wrapped mid-word in the iPad inspector column.

## Not verified yet

- A real device: the Local Network prompt, camera, background streaming and its notification
  (the app is installed on an iPhone with a development build).
- Downloading templates from Hugging Face in the app (the download code is unit-tested with a
  stub; the UI test pastes a template).
- Transcript under load: `long 20000` with the mock server, scrolling while streaming, stop,
  regenerate and branches, images, mid-stream errors (`error`), tool calls (`tool`) with MCP.
- Thinking models with interleaved tool calls (Kimi K2 Thinking, MiniMax-M2) against a real
  server: earlier reasoning is sent back as `reasoning_content`.
- iPad: keyboard shortcuts, multiple windows, Stage Manager resizing between compact and regular.
- Pages pushed inside the iPad inspector column (Server Settings, Individual Tools) may still set
  the chat's title while open.

## Known risks

- **Streaming cost**: each flush (≤ 30 per second) re-renders the last prose row's attributed
  string and re-measures it. Long single-paragraph replies may need goooeee's approach of
  appending to the text storage instead of replacing it.
- **Row cell types**: a row whose cell class changes (prose ↔ code while streaming) is reloaded
  instead of reconfigured; watch for "dequeued a different cell" crashes.
- **ATS**: `NSAllowsArbitraryLoads` is on for self-hosted HTTP servers.

## On-device models (written 2026-12-01, not compiled yet)

Plan: `docs/ON-DEVICE-PLAN.md`. Phases 1–3 are written; nothing in `Packages/GueeeLocal` or
`App/Local` has been compiled, because mlx-swift needs Swift tools 6.3 and Metal (the container
has Swift 6.2 on Linux).

**Verified on Linux** (`Packages/GueeeKit`, now 171 tests): the `.onDevice` API style, the
provider registration hook, curl and connection test skipping on-device servers, thinking as
chat-template variables (`ThinkingRequest.templateContext`), the model catalog and custom IDs,
the memory-fit check, Hugging Face file selection (variant folders, LFS sizes), `config.json` and
`generation_config.json` reading, and the chat-as-text rendering for Apple's model.

**Not compiled:**

| Area | Files | Notes |
|---|---|---|
| MLX provider and runtime | `Packages/GueeeLocal/Sources/GueeeLocal/MLXProvider.swift`, `MLXRuntime.swift` | Written against the mlx-swift-lm **3.32.3** release (checked in its source): `ModelContainer.prepare(input:)` / `generate(input:parameters:tools:)`, `Generation.chunk/.toolCall/.info`, `LLMModelFactory` / `VLMModelFactory` `loadContainer(from:using:)`, `#huggingFaceTokenizerLoader()`, `MLX.Memory.cacheLimit`. MLXLMCommon also defines `JSONValue`, `ToolCall`, `Message` and `ToolError`; the bridge qualifies them. |
| Downloads and storage | `ModelDownloader.swift`, `LocalModelStore.swift` | Own downloader (Hugging Face tree API + `URLSessionDownloadTask`) into `Application Support/GUeeeChat/Models`, excluded from backup; resumes by skipping finished files. |
| Apple's model | `AppleModelProvider.swift` | Foundation Models: `SystemLanguageModel.default.availability`, `LanguageModelSession(model:instructions:)` with a `String?`, `streamResponse(to:options:)` (cumulative snapshots → deltas). Check the initializer overload. |
| App | `App/Local/OnDeviceLibrary.swift`, `App/Local/ModelLibraryView.swift`, edits in `AppModel`, `ModelsListView`, `RootView`, `Navigator`, `AddServerView`, `ServerEditorView`, `InspectorView`, `ChatView`, `HelpView` | "On This iPhone" server created at first launch; model library; memory badges; stop on background. |
| Entitlements | `App/Resources/LocalModelChat.entitlements` | `increased-memory-limit` and `extended-virtual-addressing`: enable both for the App ID in the developer account. |

**Check first on the Mac:**
1. `cd Packages/GueeeLocal && swift test` (unit tests for the request mapping), then
   `GUEEE_LOCAL_INTEGRATION=1 swift test` downloads Qwen3.5 0.8B and chats with it.
2. Build the app. MLX doesn't run in the iOS Simulator, so on-device chat needs the iPhone; the
   rest of the app (and the server smoke test) still runs in the simulator.
3. On the iPhone 17 Pro Max: download Qwen3.5 4B, chat (thinking on and off, stop), check tok/s
   in the footer; images with Qwen3.5 2B; an MCP tool with LFM2.5; Qwen3.5 9B should be refused
   by the memory check; leave the app mid-reply (Stopped, Continue works); delete a model;
   Apple's model with Apple Intelligence on and off.

**Catalog notes:** sizes come from Hugging Face (Dec 2026). Gemma 4 E4B (5.15 GB) and Qwen3.5 9B
(5.95 GB) are listed but marked too big for a 12 GB iPhone's ~6 GB app limit. LFM3 is left out:
mlx-swift-lm 3.32.3 doesn't support it (its `main` branch does).

## Image models (written 2026-12-02, app part not compiled yet)

Ported from goooeee `dff5fbb` (image models) and `8468423` (its help text). Decided with the
owner: servers only (no Image Playground: on iOS 27 it's only a system sheet) and no on-device
image generation. Plan: `docs/IMAGE-MODELS-PLAN.md`.

**Verified on Linux** (`Packages/GueeeKit`, now **193 tests in 33 suites**): `ImageOptions`
layering (chat → model → defaults, 1024x1024 always sent), `ImageModelSupport.resolve` (model
switch → server capabilities → name patterns; never on-device), the model list's
`capabilities.chat/image_generation/image_edit` and `architecture.output_modalities`,
`/images/generations` JSON and `/images/edits` multipart bodies, base64/data-URL/link responses,
errors, file names from the prompt, prompt building (attached images are edited, else the last
image when follow-ups edit), the engine (titles from the prompt, failures on the reply), chat
models seeing earlier images by name, curl `-F` rendering, the connection tester's image step, and
the transcript's `.images` row and "Generating image…" notice. The mock server's
`--image-model` is covered by two integration tests.

**Differences from goooeee:** Local Model Chat has no model profiles, so the built-in "Image models"
profile's name patterns are a constant (`ImageModelSupport.namePatterns`), and
`Workspace.imageModel: Bool?` (chat settings → **Model Type**: Automatic / Image Model / Chat
Model) replaces a custom profile. There's no Continue, so its image-model refusal isn't ported.

**Not compiled (app):**

| Area | Files |
|---|---|
| Image row, viewer, actions | `App/Transcript/ImageViews.swift` (new): `ImagesRow` (SwiftUI cell, thumbnails cached), `ImageViewer` (full screen, `UIScrollView` zoom), `ImageActions` (Copy, Save to Photos with add-only access, Save to Files via `fileExporter`, Share, Edit This Image), `DataFileDocument` |
| Wiring | `TranscriptRows` (`.images`), `TranscriptViewController` (image menus; the cell's own context menu is off for image rows so the SwiftUI menu shows), `ChatView` (viewer, share sheet, exporter), `ChatController` (`imageModel` in options and request; no tools), `WorkspaceModel.imageModel` / `detectedImageModel` |
| Composer | Placeholder, "Image model" label instead of Thinking and tools, photos allowed for models that edit, error when attaching to a model that can't edit |
| Inspector | Badges, **Model Type** picker, **Image** section (size presets + custom, quality, count, seed, follow-ups), **Next Request Sends** for images; sampling, thinking, tools and context are hidden for image models |
| Elsewhere | Photo badge in model rows (`AddServerView.ModelRow`), Help → Image Models |
| UI test | `SmokeTests.testImageModel`: make, follow-up edit, viewer, Edit This Image, inspector, Save to Files. Needs its own fresh install and the mock server with `--image-model mock-image`. The Files exporter's button title ("Save"/"Move") may need adjusting. |

**Check first on the Mac:** build; run `testImageModel`; then a real image model (OpenAI
`gpt-image-1` with a key, or an OpenRouter image model) and Save to Photos on a device.

## Not built yet (from the plan)

Live Activity, `BGContinuedProcessingTask`, Share Extension (and with it the App Group), App
Intents/Shortcuts, Spotlight, conversation export/import, performance tests.

## Suggested next steps

1. Set the bundle ID and team in `Config/Local.xcconfig` and run on a device (step list above).
2. Extend the UI test: `long 20000`, stop, regenerate and branches, images, `error`, `tool`.
3. TestFlight.

## Decisions made while building

- The app target uses Swift 5 mode with targeted concurrency checking (as goooeee did); the package
  uses Swift 6 with complete checking.
- Transcript cells: UIKit for text-heavy rows (user messages, prose, thinking, code), SwiftUI via
  `UIHostingConfiguration` for small rows (header, footer, tool calls, tables, notices).
- Text in transcript cells isn't selectable in place; long-press → **Select Text** opens a sheet.
- The Models list only shows models the user added, not every model a server lists.
- On iPhone, tapping a model shows its chat list; at launch the last chat reopens.
