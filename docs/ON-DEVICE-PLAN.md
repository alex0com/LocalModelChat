# Plan: on-device models in Local Model Chat (MLX + Apple's model)

*Status: phases 1–3 written in the cloud container on 2026-12-01; not yet compiled. See
`docs/HANDOFF.md` → On-device models. The catalog below was corrected after checking Hugging
Face: actual 4-bit sizes are in `LocalModelCatalog`.*

## Context

Local Model Chat only talks to servers today (OpenAI-compatible and Anthropic). The owner wants models
that run on the iPhone itself: open-weight models with MLX, and (decided) Apple's built-in
on-device model too. Target device: iPhone 17 Pro Max (A19 Pro, 12 GB RAM, GPU with neural
accelerators).

What iOS 27 offers (checked Dec 2026):
- **mlx-swift-lm 3.x** (ml-explore) runs LLMs and VLMs on iOS with Metal: `MLXLLM`, `MLXVLM`,
  `MLXLMCommon`. Streaming is `AsyncStream<Generation>` with `.chunk`, `.reasoning`, `.toolCall`,
  `.info(GenerateCompletionInfo)`. `UserInput` takes `images`, `tools: [ToolSpec]`, and
  `additionalContext` (chat-template variables such as `enable_thinking`). `GenerateParameters`
  has temperature, topP, topK, minP, repetition/presence/frequency penalties, seed, maxTokens and KV
  cache options. Architectures include Qwen3.5 (text and vision), Gemma 4, LFM2/LFM2.5/LFM3,
  SmolLM3, Ministral 3, Granite 4, gpt-oss. There are 15 tool-call formats.
- **Foundation Models (iOS 27)** accepts other model providers (`MLXLanguageModel`, Core AI), and
  still has Apple's `SystemLanguageModel` (about 3B parameters, no download, needs Apple
  Intelligence). We use Foundation Models **only for Apple's model**. MLX models run through
  mlx-swift-lm directly, because Local Model Chat's engine needs raw control: MCP tool schemas, our
  thinking parser, images and token metrics.
- **Memory:** an iOS app gets about **6 GB** on a 12 GB iPhone with the
  `com.apple.developer.kernel.increased-memory-limit` entitlement (forum measurements, about 6.1 to
  6.6 GB). That ceiling decides the model list, not the 12 GB. Always check
  `os_proc_available_memory()` at runtime.
- **Background:** iOS doesn't let apps use the GPU in the background, so a local reply stops when
  the app leaves the screen.

## Models for iPhone 17 Pro Max (curated catalog, 4-bit unless noted)

| Model | Approx. size | Why | Notes |
|---|---|---|---|
| Qwen3.5-4B | ~2.7 GB | Best quality that fits; vision, thinking, tools | Default pick |
| Qwen3.5-2B | ~1.4 GB | Fast, vision | `mlx-community/Qwen3.5-2B-4bit` is in the registry |
| Qwen3.5-0.8B | ~0.6 GB | Tiny, quick tasks | |
| Gemma 4 E4B / E2B | ~3.6 / ~1.6 GB | Vision, good chat | Some community quants of Gemma 4 had broken output; test before listing |
| LFM2.5-8B-A1B (MoE) | ~4.6 GB | Fast (reported ~55 tok/s on iPhone 17 Pro), tools | Near the limit; check memory first |
| LFM2.5-2.6B, LFM2.5-VL-1.6B, LFM3-1.7B | 1–1.6 GB | Fast, good instruction following, vision (VL) | |
| SmolLM3-3B | ~1.8 GB | Thinking on/off switch | |
| Ministral-3-3B (VLM) | ~2 GB | Vision, Mistral style | |
| Qwen3.5-9B | ~5.5 GB | Highest quality | Probably **won't fit** under the ~6 GB ceiling with a KV cache; listed as "may not fit" |
| Apple on-device model | built in | No download | Text, short context |

Too big for this phone: gpt-oss-20b, Qwen3.5-27B / 35B-A3B, Gemma 4 26B / 31B, Qwen3.8-27B.
Catalog IDs are verified against Hugging Face when the catalog is written; entries that don't load
or produce bad output are left out.

## Design

**One special server, "On This iPhone".** A fixed connection with `apiStyle = .onDevice`. Each
downloaded model is a workspace under it, exactly like server models (the one-workspace-per-model
rule is unchanged). Apple's model appears as model `apple.system` under the same server.

**Package split, so Linux CI keeps working.** MLX needs Metal and doesn't build on Linux.
- `GueeeCore` (Linux-testable) gets only the seams:
  - `APIStyle.onDevice`
  - `ServerConnection.onDevice()` preset and `isOnDevice`
  - A registration hook `ProviderFactory.onDeviceProvider: (@Sendable (ServerConnection) -> InferenceProvider)?`, which the app sets at launch
  - `ConnectionTester`, `CurlRenderer` and `SettingsResolver.sentFields` treat `.onDevice` as "no HTTP"
- **New package `Packages/GueeeLocal`** (iOS/macOS only), depending on `GueeeCore`, mlx-swift-lm
  (`MLXLLM`, `MLXVLM`, `MLXLMCommon`), swift-huggingface and swift-transformers:
  - `LocalModelCatalog`: curated entries (HF ID, name, size, kind LLM/VLM, capabilities,
    fit note) plus custom IDs.
  - `LocalModelStore` (actor): downloads with progress into
    `Application Support/Models` (excluded from backup). Lists installed models with their size
    on disk, deletes them, checks free space. Reads `config.json` (`model_type`,
    `max_position_embeddings`, vision config) to fill `RemoteModel` (context length,
    `inputModalities`).
  - `LocalModelRuntime` (actor, one model loaded at a time):
    - Picks the LLM or VLM factory by `model_type`.
    - Checks `os_proc_available_memory()` against the model size plus headroom before loading.
    - Sets `MLX.GPU.set(cacheLimit:)`.
    - Unloads on memory warning or when another model loads.
    - Reports load progress.
  - `MLXProvider: InferenceProvider`:
    - `listModels()` returns the installed models.
    - `stream(_:)` maps `ChatRequest` to `UserInput`:
      - messages and images become chat messages
      - `ToolDefinition.openAIJSON` becomes `ToolSpec`
      - the thinking choice becomes `additionalContext` via `ThinkingRequest`, using its
        `chat_template_kwargs` fields
      - `settings.sentSampling` becomes `GenerateParameters`
    - It maps `Generation` back to `StreamEvent`:
      - `.chunk` → `contentDelta`
      - `.reasoning` → `reasoningDelta`
      - `.toolCall` → `toolCallDelta`
      - `.info` → `usage` plus `serverTimings` (prompt tok/s, generation tok/s)
      - the stop reason → `finished`
    - Task cancellation stops generation. `makeURLRequest` throws "not applicable".
  - `AppleModelProvider: InferenceProvider` (Foundation Models):
    - `SystemLanguageModel.default` availability becomes the status shown in the app.
    - The chat history goes into `instructions` plus a transcript prompt, and
      `streamResponse` yields `contentDelta`.
    - Sampling covers temperature and maximum response tokens only.
    - No tools or images in the first version.
- **Thinking for local models is automatic.** After download, read the model's own chat template
  (`chat_template.jinja` / `tokenizer_config.json`) with
  `ChatTemplateSource.template(from:)`, run `ThinkingTemplateAnalyzer.analyze`, and store the
  result in `Workspace.thinkingTemplate`. The existing Thinking menu then works unchanged.
- **Background behavior:** when the scene goes to the background, cancel running local
  generations. The reply ends as stopped, and the existing Continue / Retry handles it. A later
  phase tries `BGContinuedProcessingTask` with GPU resources, if iOS 27 allows it on this device.

## App changes (representative files)

- `App/Resources/LocalModelChat.entitlements`: `increased-memory-limit` and
  `extended-virtual-addressing`. This needs the owner's team.
- `project.yml` and the project: add the `GueeeLocal` package. In `LocalModelChatApp` / `AppModel`,
  register the on-device provider and create the "On This iPhone" connection on first launch.
- `App/Servers/AddServerView.swift`: an "On This iPhone" option that opens the model library.
- New `App/Local/ModelLibraryView.swift` and `ModelDownloadRow.swift`:
  - The curated list with size and a "fits / may not fit" badge from available memory.
  - A field for any mlx-community ID.
  - Download, cancel and delete, and total storage used.
  - Reached from Add Model under the device server and from Settings → On-Device Models.
- `App/Navigation/ModelsListView.swift`: the device section (status "Ready" or "Loading…").
- `App/Servers/ModelPickerSheet.swift`: for `.onDevice`, show the installed models and link to
  the library.
- `App/Servers/ServerEditorView.swift` and `App/Inspector/InspectorView.swift`: for `.onDevice`,
  hide URL, key, curl and test; show memory use, load and unload, and thermal state.
- `App/Models/ChatController.swift` / `AppModel.scenePhaseChanged`: stop local generations on
  background. Show "Loading model…" before the first token.
- `App/Help/HelpView.swift`: a topic on on-device models (memory, storage, background, battery).

## Phases

1. **Seams in `GueeeCore`** plus Linux tests: `.onDevice`, the provider hook, and the tester, curl
   and sent-fields handling.
2. **`GueeeLocal` core:** store, runtime and `MLXProvider`, text models first (Qwen3.5-0.8B as the
   smoke model). Tests on macOS with `swift test`, using a tiny model downloaded on first run.
3. **App UI:** device server, model library, downloads, and memory check. First chat on the
   iPhone.
4. **Vision and tools:** VLM images; MCP tools through `ToolSpec`; automatic thinking from the
   template.
5. **Apple's model** through Foundation Models.
6. **Hardening:** memory warnings, thermal state, interrupted downloads, catalog verification on
   the 17 Pro Max, and the background-GPU experiment.

## Verification

- Linux CI: `swift test` in `Packages/GueeeKit` (new tests for `.onDevice` handling).
- macOS: `swift test` in `Packages/GueeeLocal` with a tiny model. It covers the request mapping,
  streaming events, thinking split, cancellation, and metrics in `info`.
- **On the iPhone 17 Pro Max** (MLX doesn't run in the iOS Simulator):
  - Download Qwen3.5-4B and chat. Check tok/s in the footer, thinking on and off, and stop.
  - Send an image to Qwen3.5-2B.
  - Make an MCP tool call with LFM2.5.
  - Try loading Qwen3.5-9B: the memory check should refuse it cleanly, not crash.
  - Background the app mid-reply: the reply shows Stopped and Continue works.
  - Delete a model and confirm the storage is freed.
  - Test Apple's model with Apple Intelligence on, and the "not available" state with it off.
- UI test (`UITests/SmokeTests.swift`): the server path still passes. A device-only test opens
  the library, downloads the smallest model, and gets a reply.
