# Plan: image models in Local Model Chat (port of goooeee `dff5fbb`)


## Context

goooeee gained image models on 2026-12-01 (`dff5fbb`, docs in `8468423`): models served through
the **OpenAI Images API** answer through `/images/generations` and `/images/edits` instead of
chat. Each message is a prompt, the reply holds the images, an attached image is edited, and a
follow-up edits the last image. This works with OpenAI's gpt-image, OpenRouter, and local
OpenAI-compatible image servers.

Local Model Chat should do the same for **its servers**. Decided with the owner: **servers only**. There
is no Image Playground; on iOS 27 that's only a system sheet, because `ImageCreator` no longer
works. There's also no on-device image generation: mlx-swift-lm has no diffusion models, and
Core ML Stable Diffusion is a separate, lower-quality stack.

The core is a near-direct port: about 490 new lines and about 300 edited. The UI is rewritten for
iOS. The one design change: goooeee falls back to **model profiles** to spot image models, and
Local Model Chat removed profiles, so it decides from the server, a name list, and a per-model switch.

## How a model counts as an image model (Local Model Chat)

Checked in order:

1. **This model's switch** (new `Workspace.imageModel: Bool?`): Automatic / Image model / Chat
   model. It's in Chat settings → Model, and in Add Model when the guess is unsure.
2. **What the server says** in `/v1/models` (ported `ModelListParser` change):
   - `capabilities.image_generation`, `capabilities.chat` and `capabilities.image_edit`
   - or OpenRouter's `architecture.output_modalities`
   - `RemoteModel.usesImagesAPI` means the model makes images and can't chat
3. **The name**, using goooeee's built-in "Image models" patterns: `^gpt-image`, `^dall-e`,
   `qwen-?image`, `flux…`, `stable-?diffusion`, `sdxl`, `hidream`, `z-image`.
   `ImageModelSupport.resolve(model:override:modelID:)` replaces goooeee's `(model:profile:)`.

On-device workspaces are never image models.

## Port into GueeeKit (Linux-tested)

- **New, copied and adapted from goooeee at `dff5fbb`:**
  - `Models/ImageGeneration.swift`: `ImageOptions` (size, quality, count, seed, edits previous;
    `defaults` with size 1024×1024) and `ImageModelSupport`, with the resolve change above
  - `Providers/ImageGenerationClient.swift`:
    - `/images/generations` as JSON, `/images/edits` as a multipart form
    - reads `b64_json` and `url`
    - `ImageFormat` (MIME type and pixel size from the bytes) and the `ImageGenerating` protocol
  - `Chat/ImageGenerationRun.swift`:
    - `ImagePromptBuilder`: the last user message is the prompt; its images are edited, else the
      last earlier image
    - `ImageFileName`
    - `GenerationRun.runImageGeneration`
- **Edits:**
  - `ChatEngine`: `GenerationRequest.imageModel`, `makeImageClient`, and branching in `run()`.
    On-device connections get an unavailable client.
  - `PromptAssembler.assistantText`: chat models see earlier images as "[Generated image “…”]".
  - `ServerCapabilities` / `RemoteModel`: `supportsChat`, `generatesImages`, `editsImages`,
    `usesImagesAPI`.
  - The `ModelListParser` change in `OpenAIChatProvider.swift`.
  - `SettingsOverrides.image`, and `EffectiveSettings.image` resolved chat → model → defaults.
  - `ConnectionTester`: an `.image` step that makes one 512×512 image instead of the chat checks.
  - `CurlRenderer`: "Generate an image" and "Edit an image" (multipart `-F`).
  - `GueeeTranscript`: `TranscriptRow.Kind.images(ImagesContent)` and
    `TranscriptOptions.imageModel`, so an image reply in progress says so.
- **Not ported:** goooeee's `ModelProfile.imageGeneration` and `model-profiles.json` (Local Model Chat has no
  profiles); the patterns go in a small constant instead.
- **Tests:** port `ImageGenerationTests.swift` (311 lines) and the transcript and integration
  additions, replacing profile cases with the override and name-pattern rules. Add tests for the
  resolve order and the on-device exclusion.
- **Mock server:** port the `mock_server.py` change (`--image-model NAME`: solid-color PNGs, red
  for new images, blue for edits, refuses chat).

## iOS app

- **`WorkspaceModel`:** `imageModel: ImageModelSupport?`, from the server capabilities, the
  workspace override and the name.
- **`ChatController`:**
  - `makeOptions()` and `startGeneration` set `transcript.options.imageModel`
  - pass `imageModel` in `GenerationRequest`
  - send no tools to image models
- **Transcript:**
  - New `ImagesRow` (SwiftUI, in `TranscriptRows.swift`) for `.images`: images side by side at
    their aspect ratio, at most about 512 pt tall, with thumbnails from `AttachmentLoader`.
  - Tapping an image opens a full-screen viewer with zoom, Share and Save to Photos.
    `NSPhotoLibraryAddUsageDescription` is already in Info.plist.
  - The context menu adds:
    - Copy Image
    - Save to Photos
    - Save to Files (reusing the `fileExporter` path)
    - Share
    - "Edit This Image", which attaches it to the composer
  - `TranscriptViewController.category`: `.images` uses the SwiftUI cell; the existing default
    branch covers it.
- **Composer (`ComposerView`):**
  - For image models, the placeholder reads "Describe an image, or attach one to edit it".
  - Thinking and tools are hidden.
  - Attaching an image to a model that can't edit shows an error.
  - Photos, Camera and Files stay available for edits even when the model "has no vision".
- **Inspector (`InspectorView`):** for image models, an Image section replaces sampling and
  thinking:
  - size (presets plus custom W×H, checked with `ImageOptions.isValidSize`), quality, count,
    seed, and "Edit the last image"
  - the This Chat / This Model scope
  - what is sent (`ImageOptions.sentFields`)
  - the Automatic / Image / Chat model switch
- **Add Model / model picker:** an image badge on image models, using the same rule.
- **Help:** an "Image models" topic, adapted from goooeee's `8468423` `HelpContent` text.
- **Not ported:** `3745eda`, selectable table text across cells. It's specific to goooeee's
  AppKit table cells. Optionally, add `.textSelection(.enabled)` to the SwiftUI table row.

## Verification

- **Linux:** `swift test` in `Packages/GueeeKit` covers the image tests, resolve order, request
  bodies, multipart, response decoding, prompt building, curl, tester and transcript rows.
- **Mac, simulator:**
  - Run `python3 Tools/MockServer/mock_server.py --port 8080 --image-model mock-image`.
  - Add the server and open `mock-image`.
  - Prompt and get a red image; send a follow-up and get a blue edit; attach a photo and edit it.
  - Change the size in the inspector and check the sent fields.
  - Run the connection test (image step) and check the curl tab (both image requests).
- **UI test:** extend `UITests/SmokeTests.swift` with an image flow against the mock server: make
  an image, edit it, and save it to Files.
- **Real server, optional:** OpenAI `gpt-image-1` with a key, or OpenRouter with an image model.
  Use the existing `testRealServer` path with `TEST_RUNNER_SERVER_ADDRESS`.
