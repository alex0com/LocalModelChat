# Handoff: from the cloud container to the Mac

GUeeeChat was written in a Linux container. The `GueeeKit` package builds and its tests pass
there; **the iOS app has never been compiled**. This page lists what's verified, what isn't, and
where to start on the Mac.

## What's verified

`Packages/GueeeKit` builds and passes its tests on Linux (Swift 6.2.1, Swift 6 language mode,
complete concurrency checking): **147 tests in 25 suites**.

| Module | Origin | Covered by tests |
|---|---|---|
| `GueeeCore` | goooeee's `GoooeeeCore`, adapted | Request building per engine, SSE parsing, reasoning splitting at every chunk boundary, metrics, settings resolution, curl rendering, connection tester, persistence with full-text search, chat engine and agentic loop; **new:** one workspace per (server, model), remove/recover, server delete cascade, Continue with Another Model, LAN discovery |
| `GueeeMCP` | goooeee's `GoooeeeMCP` | Tools, progress, prompts, resources, reconnects, malformed output, timeouts (tests use the stdio mock server, which only runs on macOS/Linux) |
| `GueeeMarkdown` | unchanged | Incremental markdown, math protection, highlighter, code file names |
| `GueeeTranscript` | unchanged | Row building, signatures, paging, diffs |

Run them on the Mac with `cd Packages/GueeeKit && swift test`.

### What changed in the package compared with goooeee

- **One workspace per (connection, model)**: `Workspace` has no name, window or terminal state; its
  `modelID` is required and never changes. The database enforces `UNIQUE(connectionID, modelID)`.
  New API: `openWorkspace(connectionID:modelID:)`, `unlistWorkspace(id:)`, `conversationCounts()`,
  `allDeletedConversations()`, `saveWorkspaceOrder(_:)`. Recovering a chat re-lists its workspace.
  Deleting a connection deletes its workspaces and chats.
- **Custom chat templates removed**: no Jinja, no `/v1/completions` provider, no Template test step,
  no `swift-jinja` dependency.
- **No launch commands or default model** on `ServerConnection`.
- **stdio MCP** stays in the package (`#if os(macOS) || os(Linux)`) only so the tests can run the
  mock MCP server. On iOS, connecting a stdio server throws `MCPConnectionError.stdioUnsupported`,
  and the app's import skips stdio entries.
- **`ConversationCopier`** (Continue with Another Model) and **`NetworkDiscovery`** (subnet scan)
  are new.
- `AppSettings`: terminal settings removed, `haptics` added, default font sizes are iOS sizes at
  the default Dynamic Type size.
- The package declares `.iOS(.v26)` because swift-tools 6.2 has no `.v27`; the app target is iOS 27.

## What isn't verified

Everything under `App/` (about 9,300 lines). It has been parsed with `swiftc -parse` and reviewed
by hand, but never type-checked against the iOS SDK. Expect a round of compile errors: wrong
argument labels, a missing `@MainActor`, an optional to unwrap, an API that's named differently.

| Area | Files | Risk |
|---|---|---|
| App shell, models | `App/GUeeeChatApp.swift`, `App/Models/` | Low to medium |
| Navigation (split view, Models list, chat list, Recently Deleted) | `App/Navigation/` | Medium: selection-driven navigation on iPhone vs iPad |
| Servers (add flow, discovery, editor, test, curl, model picker) | `App/Servers/`, `App/Services/NetworkTools.swift` | Medium: `getifaddrs` and `NWConnection` code |
| Chat screen, composer, inspector | `App/Chat/`, `App/Inspector/`, `App/Common/` | Medium: Liquid Glass modifiers, `onKeyPress`, photos/camera/files |
| Transcript | `App/Transcript/` | **High**: collection view self-sizing of text views, diffable updates while streaming, scroll anchoring |
| Settings, profiles, MCP, help | `App/Settings/`, `App/MCP/`, `App/Help/` | Low to medium |

## Known risks to check first

- **Transcript self-sizing** (`TranscriptCells.swift`): `UITextView` cells with scrolling disabled
  inside a stack view, in a list layout with `selfSizingInvalidation = .enabledIncludingConstraints`.
  The user bubble hugs its text with a `>=` leading constraint; check that long messages wrap and
  short ones hug.
- **Streaming cost**: each flush (≤ 30 per second) re-renders the last prose row's attributed
  string and re-measures it. Long single-paragraph replies may need the goooeee approach of
  appending to the text storage instead of replacing it.
- **Row cell types**: a row whose cell class changes (prose ↔ code while streaming) is reloaded
  instead of reconfigured; check for "dequeued a different cell" crashes.
- **iOS 26/27 APIs used**: `glassEffect(_:in:)`, `navigationSubtitle(_:)`, `toolbarTitleMenu`,
  `.inspector`, `@Entry` in `FocusedValues`, `symbolEffect(.rotate)`. Adjust names if the SDK
  differs.
- **SwiftMath** (`MathRenderer.swift`): `MathImage(latex:fontSize:textColor:labelMode:textAlignment:)`
  and `asImage()`. Everything is behind `#if canImport(SwiftMath)`.
- **ATS and Local Network**: `NSAllowsArbitraryLoads` is on for self-hosted HTTP servers. Check
  the Local Network prompt appears when discovery starts or a LAN address is used.
- **Background**: `BackgroundActivity` uses `beginBackgroundTask` and local notifications. The
  `BGContinuedProcessingTask` and Live Activity parts of the plan aren't built yet.

## Not built yet (from the plan)

Live Activity, `BGContinuedProcessingTask`, Share Extension (and with it the App Group), App
Intents/Shortcuts, Spotlight, conversation export/import, performance tests, UI tests.

## Suggested order on the Mac

1. `brew install xcodegen` and `xcodegen generate` if `GUeeeChat.xcodeproj` is missing or stale.
   Open the project and let Xcode resolve packages.
2. Build for an iPhone simulator. Fix compile errors file by file; the package is already correct,
   so errors are in `App/`.
3. Start the mock server on the Mac. The simulator reaches the Mac's `127.0.0.1`:
   `python3 Tools/MockServer/mock_server.py --engine llamacpp --port 8080 --vision --tps 80`
4. In the app: Add Server → Server Address `127.0.0.1:8080` → pick a model. Then check, in order:
   sending and streaming; thinking (`think`); long output and scrolling (`long 20000`); stop;
   regenerate and branches; images; errors (`error`).
5. On a real device: LAN discovery against llama-server started with `--host 0.0.0.0`.
6. Then iPad: three columns, inspector column, keyboard shortcuts, multiple windows.
7. Set the bundle ID and team in `Config/Local.xcconfig` for device builds and TestFlight.

## Decisions made while building

- The app target uses Swift 5 mode with targeted concurrency checking (as goooeee did); the package
  uses Swift 6 with complete checking.
- Transcript cells: UIKit for text-heavy rows (user messages, prose, thinking, code), SwiftUI via
  `UIHostingConfiguration` for small rows (header, footer, tool calls, tables, notices).
- Text in transcript cells isn't selectable in place; long-press → **Select Text** opens a sheet.
- The Models list only shows models the user added, not every model a server lists.
- On iPhone, tapping a model shows its chat list; at launch the last chat reopens.
