# Local Model Chat — iOS & iPadOS Implementation Plan

**Local Model Chat** is a native iPhone and iPad chat client for LLM inference servers on your Mac, on your
LAN, or on the internet. It never runs a model.

- **All code lives in `alex0com/gueee`.** That repository holds the app, its package, tests, tools
  and docs.
- **`alex0com/goooeee` (the macOS app) is reference only.** We read it to learn what to build,
  which server quirks matter and what worked. We never change it, link to it or depend on it.

---

## 0. Summary

| Topic | Decision (see §16) |
|---|---|
| Repository | `alex0com/gueee`  |
| Platforms | iPhone + iPad, one universal app. **iOS / iPadOS 27 minimum** |
| Core simplification | **One workspace per connection per model.** A workspace *is* "this model on this server". It is created automatically and can't be duplicated (§3) |
| UI | SwiftUI throughout, plus a **UIKit `UICollectionView` + TextKit 2 transcript** for streaming performance (with a SwiftUI spike in M1) |
| Navigation | The **Mail pattern**: Models (grouped by server) → Chats → Chat. Three columns on iPad, a push stack on iPhone. Settings in an **inspector** (a trailing column on iPad, a sheet on iPhone) |
| Servers | llama.cpp, vLLM, mlx_lm, mlx-vlm, DwarfStar 4, LM Studio, Ollama, OpenAI, Anthropic, any OpenAI-compatible server |
| Tools | MCP over **Streamable HTTP and SSE** only (iOS cannot spawn processes), plus **llama.cpp server tools** (`/tools`) |
| Dropped vs. goooeee | Terminal, launch commands, stdio MCP, localhost discovery, **custom chat templates (Jinja + /v1/completions)**, manual workspace creation/renaming/duplicating, switching a workspace's model, "regenerate with another model" |
| Added for iOS | LAN discovery, Photos/camera input, Share Extension, Live Activity and notifications for background generations, App Intents/Shortcuts, Dynamic Type, haptics |
| Storage | SQLite (GRDB, WAL, FTS5); Keychain for secrets; local only in v1 (App Group container once the Share Extension exists) |
| Distribution | App Store / TestFlight with the owner's Apple Developer account, set up once the code is on the owner's Mac |

---

## 1. goooeee features, and what happens to each in Local Model Chat

| goooeee (macOS) | Local Model Chat (iOS / iPadOS) | § |
|---|---|---|
| Window = workspace (server + model + chats + settings + tools); any number per connection; the model can be changed | **One workspace per (connection, model)**, created by picking a model. Changing the model means opening that model's workspace | 3 |
| New Workspace sheet, rename, duplicate, Workspaces window | Gone. The sidebar lists models grouped by server | 3 |
| 3-pane window: sidebar · chat · inspector | `NavigationSplitView` (3 columns) + `.inspector` | 3 |
| Model menu in the title bar | Title menu: jump to another model on the same server, or continue the chat with another model | 4.3 |
| Streaming chat, Markdown, tables, code, LaTeX, thinking blocks, Stop thinking | Keep all of it | 6 |
| Speed stats (PP/TG/avg/TTFT, prompt progress) | Keep. A compact footer that expands when tapped | 4.2 |
| Edit / regenerate / continue / branches ‹2/3› | Keep (regenerate always uses the workspace's model) | 4.2 |
| Attachments: images, PDF, text, paste | Keep, and add **PhotosPicker, camera, Files, drag & drop, Share Extension** | 4.4 |
| Swipe to delete/pin, Recently Deleted (30 days) | Native swipe actions; Recently Deleted as in Notes/Photos | 4.8 |
| ⌘K search with FTS5 | `.searchable` with scopes *This Model / All* | 4.8 |
| Sampling with sources: chat → workspace → connection → profile → server | Same layers. The "workspace" layer is now simply **"this model on this server"** | 4.5 |
| Model profiles (built in, editable) | Keep | 4.7 |
| Connection tabs: General, Model & Sampling, Thinking, Template, Launch, Test, curl | Form with sub-pages. **No Launch, no Template, no default model** (workspaces are per model) | 4.8 |
| MCP stdio / HTTP / SSE; prompts `/`, resources `@`; elicitation; sampling; `mcpServers` JSON import | **HTTP + SSE only**; everything else kept; JSON import skips stdio entries and explains why | 7 |
| Agentic loop + permission prompts (once / tool / server / deny) | Keep. The permission prompt is an inline card in the transcript | 7 |
| Terminal, Start Server, Paste into Terminal | **Drop.** Shell code gets Copy / Share. llama.cpp router load/unload works over HTTP and is kept | |
| Code block Save As / Preview | **Save to Files** (`fileExporter`, file name taken from the reply) + Share; HTML/SVG in a SwiftUI `WebView` sheet | |
| Local discovery on 127.0.0.1 | **LAN discovery** (on a phone, `localhost` is the phone) | 5.2 |
| Help window | Help in Settings + troubleshooting inside error states | 4.7 |
| Fonts per text type, ⌘+/− | **Dynamic Type** with a size offset and font design per text type; ⌘+/− with a keyboard | 8 |
| Keyboard shortcuts | iPad with a hardware keyboard, shown in the iPadOS menu bar | 8 |
| Jinja template fallback | **Dropped** (custom model chat templates are out of scope) | |
| Anthropic API | Keep | |

---

## 2. iOS platform constraints

1. **No localhost server.** The model runs on another machine. **llama-server listens on
   127.0.0.1 by default**, so onboarding and error messages must say "start it with
   `--host 0.0.0.0`" (or the equivalent flag for each engine).
2. **Local Network privacy.** We show our own short explanation, then trigger the system prompt.
   This needs `NSLocalNetworkUsageDescription` and `NSBonjourServices`.
3. **App Transport Security.** Local servers use plain `http://`. `NSAllowsLocalNetworking`
   covers `.local`/unqualified hosts. Raw IPs and remote HTTP hosts (for example, Tailscale names)
   may need `NSAllowsArbitraryLoads` with an App Review justification. **Check in M0.**
4. **Backgrounding** stops streams soon after the app leaves the screen (§5.4).
5. **No child processes**: no stdio MCP, no terminal.
6. **Memory**: chats are loaded in pages; images are downscaled before storage.
7. **Network changes** (`NWPathMonitor`): a LAN server is unreachable on cellular, and the error
   says so.

---

## 3. The simplified workspace model

### 3.1 Rules
- **Connection** = one server (URL, engine, API key, headers, server-level defaults).
- **Workspace** = exactly **one per (connection, model ID)**, enforced by
  `UNIQUE(connectionID, modelID)` in the database.
  - It is **created automatically** the first time the user opens that model on that server
    (onboarding, *Add Model…*, the title menu, App Intents). The user never fills in a "new
    workspace" form.
  - It has **no name of its own**. It shows as the model's name, under its server.
  - Its model **never changes**. Choosing another model opens (or creates) that model's
    workspace.
  - It holds: its chats, setting overrides for this model on this server, enabled tools, tool
    permission grants, sort order, last-opened time.
- **Chat** belongs to one workspace, so every reply in it comes from the same model on the same
  server.

### 3.2 What this changes compared with goooeee

| goooeee | Local Model Chat |
|---|---|
| New Workspace sheet, rename, duplicate | None. *Add Model…* under a server |
| Change a workspace's model; each message records its model | Not possible. Open the other model's workspace (messages still record the model, for export) |
| Two workspaces on the same server and model | Not possible |
| Regenerate with another model | Dropped. Use **Continue with Another Model…** |
| Move a chat to another workspace | **Continue with Another Model…** copies the chat's active branch into a new chat in the target model's workspace and opens it. The original stays where it was |
| Connection's default model | Dropped. The app reopens the last-used workspace |
| Workspace-scope settings | Shown as **"This Model"** (that model on that server) |

### 3.3 Edge cases
- **The model disappears from the server** (unloaded, renamed, the connection URL changed): the
  workspace stays. Its row is dimmed ("Not on server"), its chats stay readable, and the composer
  is replaced by a card: *Load Model* (llama.cpp routers), *Continue with Another Model…*,
  *Refresh*.
- **Deleting a model's workspace** (swipe → *Remove*): asks first, showing the chat count. Its
  chats go to Recently Deleted. Recovering a chat brings back its workspace.
- **Deleting a connection** removes all its workspaces the same way (one confirmation listing
  them).
- **Model IDs** are stored exactly as the server reports them (llama.cpp aliases, mlx paths).
  Display names are shortened for the UI (path and `.gguf` suffix removed). The full ID is shown
  in the inspector.
- **Duplicate-looking IDs** (same model under two IDs) are separate workspaces. This is correct,
  because the server treats them as separate models.

---

## 4. Navigation and screens

### 4.1 iPhone (compact): a push stack, like Mail

```
 Models                     ›  Chats                     ›  Chat
┌───────────────────────┐    ┌───────────────────────┐    ┌──────────────────────────┐
│ Models            ⚙︎  │    │ ‹ Models          ✎   │    │ ‹   qwen3-32b ▾      ⓘ   │
│ STUDIO ● llama.cpp    │    │   qwen3-32b · Studio  │    │     ● Studio · llama.cpp │
│   qwen3-32b       12 ›│    │ 🔍 Search             │    │                          │
│   gemma-3-27b      4 ›│    │ Pinned                │    │             Who are you? │
│   + Add Model…        │    │  Rust bug             │    │ ▸ Thought for 4.1 s      │
│ OPENAI ○              │    │ Today                 │    │ I am Qwen…               │
│   gpt-5            3 ›│    │  Diagram Q   ◀Delete  │    │ 74 t/s · 93 tok  ⧉ ↻ ‹›  │
│   + Add Model…        │    │ Yesterday             │    │┌────────────────────────┐│
│ + Add Server…         │    │  Llama notes          │    ││ + Message…           ↑ ││
│ Recently Deleted      │    │                       │    ││ 🛠 2 · 🧠 Medium  2.1k ││
└───────────────────────┘    └───────────────────────┘    └──────────────────────────┘
```

- The **Models** list has one section per server. The header shows the server name, a status dot
  and the engine; its menu has *Add Model…*, *Edit Server*, *Test*, *Delete Server*. Rows are the
  workspaces on that server, with chat counts and a "loaded" marker on llama.cpp routers. Swipe a
  row to *Remove*. Drag to reorder.
- Only models the user has added appear. A server with 100 models (OpenAI) doesn't flood the
  list.
- The app **restores the last workspace and chat** on launch. Users with one model rarely see the
  Models level.
- **ⓘ** opens **Settings for this chat/model** (the inspector) as a sheet with `.medium`/`.large`
  detents.

### 4.2 iPad (regular): three columns + an inspector

```
┌───────────────┬────────────────────┬──────────────────────────────────┬───────────────────┐
│ Models        │ qwen3-32b    ✎     │  qwen3-32b ▾  ● Studio      ⓘ   │ Settings          │
│ STUDIO ●      │ 🔍 Search          │                                  │ [This Chat|Model] │
│  qwen3-32b 12 │ Today              │   …transcript…                   │ ● Vision ● Tools  │
│  gemma-3   4  │  Diagram Q         │                                  │ 262k ctx          │
│  + Add Model  │  Plan trip         │                                  │ Sampling  source  │
│ OPENAI ○      │ Yesterday          │                                  │  temp 0.6 profile │
│  gpt-5     3  │  Llama notes       │ ┌──────────────────────────────┐ │ Thinking  Medium  │
│ ⚙︎ Settings   │                    │ │ + Message…                 ↑ │ │ Tools · System    │
└───────────────┴────────────────────┴──────────────────────────────────┴───────────────────┘
```

- `NavigationSplitView(sidebar:content:detail:)`. The default visibility is `.doubleColumn`
  (Chats + Chat); the Models column is one tap away.
- `.inspector(isPresented:)` gives the trailing column. In narrow windows it becomes a sheet
  automatically.
- **Multiple windows** (Stage Manager / iPadOS windowing): *Open in New Window* on a model row.
  Each window restores its own workspace and chat (`WindowGroup(for: Workspace.ID)`).
- Pointer hover effects and right-click context menus.

### 4.3 Chat title menu
- Title = the model's display name; subtitle (`navigationSubtitle`) = status dot · server ·
  engine.
- The menu:
  - **Other models on this server you've added** (each opens that workspace's newest chat, or a
    new one).
  - **Other Model…**: a searchable sheet of every model the server reports (load state and Load /
    Unload swipe actions on llama.cpp routers). Picking one creates or opens its workspace.
  - **Continue with Another Model…**: the same sheet, but copies this chat (§3.2).
  - **Settings** (inspector) · **Edit Server**.

### 4.4 First run: "Connect to a server"
1. **Find servers on your network** (§5.2): a live list such as "llama.cpp · 192.168.1.20:8080".
2. Or **enter an address** (host, port; the engine is detected by probing), or **pick a cloud
   provider** and enter an API key.
3. **Pick a model**. This creates the connection and that model's workspace, and opens a new
   chat. The empty state shows the model, context size and vision/tools badges, plus starter
   prompts.
4. A "Can't find your server?" card covers: same Wi-Fi, `--host 0.0.0.0`, firewall, and Local
   Network permission (with a link to Settings if it was denied).

### 4.5 Chat
- **Transcript** (§6): user bubbles on the trailing side, assistant output full width, thinking
  and tool-call disclosure blocks.
- **Actions**: the last reply has an inline row: Copy · Regenerate · ‹ 2/3 › · More. **Long
  press / right-click** on a message: Copy, Copy as Markdown, **Select Text** (a sheet with
  selectable text), Share, Edit, Regenerate, Continue, Show Raw Output, Delete Branch. Editing a
  user message offers *Send as New Branch* / *Save Only*.
- **Stats footer**: one line ("74 t/s · 93 tok · 1.1 s"). Tap it for *Reading / Generation*
  details. During prompt processing: "Reading prompt 12.4k / 32k (8k cached)" with a progress bar.
- **Jump to latest** while scrolled up; auto-scroll only while at the bottom.
- **Errors** are inline cards with actions: "Can't reach 192.168.1.20:8080. Are you on the same
  Wi-Fi? [Retry] [Edit Server]".
- **Tool permission card**: *Allow Once · Always Allow This Tool · Always Allow This Server ·
  Deny*, with the tool, server and pretty-printed arguments.

### 4.6 Composer
- Pinned to the bottom with `safeAreaBar(edge: .bottom)` (Liquid Glass). Grows to about 6 lines,
  then scrolls. `scrollDismissesKeyboard(.interactively)`.
- **+** menu: Photo Library, Camera, Files, MCP Prompt…, MCP Resource…. Image items are disabled,
  with an explanation, when the model has no vision.
- **/** suggests MCP prompts; **@** suggests resources.
- Chips: attachments, Tools (🛠 count → tools sheet), Thinking (Default / Off / Low / Medium /
  High / Max), context counter "2.1k / 262k".
- **Send ↑** changes to **Stop ■**. Text typed during an agentic loop is a **steering message**.
- **Return**: the software keyboard inserts a new line. With a hardware keyboard, Return sends
  and ⇧Return inserts a new line (a setting).
- Pasting images attaches them; pasted text over 2,500 characters becomes a text attachment.
  A draft is kept per chat. Dictation uses the system keyboard.

### 4.7 Settings for this chat / model (the inspector)
- **Model**: full model ID, status, Refresh, badges (Vision, Tools, context size), *Server…*.
- **Scope**: segmented *This Chat / This Model*. "This Model" means this model on this server,
  for all its chats.
- **Sampling** rows show value + **source badge** (*you / profile / server / not sent*). Tap to
  edit; swipe to reset. *Advanced Sampling* is a pushed page.
- **Thinking**, **Tools** (per-server and per-tool toggles), **System prompt** (pushed editor),
  **Context** gauge, **Chat stats**.
- Precedence: chat → this model → server (connection) → model profile → server-reported defaults.

### 4.8 Servers (connections)
- Reached from a section header in the Models list, the title menu, or Settings → Servers.
- **Editor** (`Form`):
  - *Server*: name, engine, URL, API prefix, API style, a read-only "Chat requests go to…" row.
  - *Authentication*: API key (`SecureField` → Keychain), extra headers.
  - *Defaults*: profile (Auto / choose), defaults policy (profile first / server first),
    vision/tools overrides.
  - Pushed pages: **Sampling & Thinking**, **Test**, **curl**
    (timeout, extra JSON). These are server-wide defaults; each model can override them.
- **Test**: *Run Test* → a checklist (reachability, auth, models, capabilities, streaming,
  optional vision, optional tool calling); tap a step to see the raw request/response.
- **curl**: one row per command with Copy / Share; the key is masked until revealed.
- **Import / export** server JSON (keys excluded) via Files / AirDrop / share sheet.

### 4.9 App Settings, Search, Recently Deleted
- **Settings** (sheet with `NavigationStack`): General (appearance, titles, ask before deleting,
  keep deleted N days) · Text (per-type size offset + design on top of Dynamic Type, line spacing,
  code theme) · Chat (hardware-keyboard send key, thinking display, Markdown options, stats, tool
  expansion, math, paste-to-file length, image megapixels, PDF as images, Continue, haptics) ·
  Servers · Tools & MCP · Model Profiles · Advanced (raw output, reasoning parsing, exclude
  reasoning from context, global extra JSON, export/import, reset) · Help.
- **Search**: `.searchable` on the chat list with scopes *This Model / All*. FTS5 snippets; a
  result opens the chat at that message.
- **Recently Deleted**: at the bottom of the Models list. Recover / Delete swipe actions,
  Recover All / Delete All, as in Notes.

---

## 5. Networking

### 5.1 Providers
`OpenAIChatProvider` (the default for every engine) and `AnthropicMessagesProvider`. One `RequestBuilder`, also used by
`CurlRenderer`. Engine presets declare which request keys they accept and cover default ports,
reasoning fields, speed sources, thinking translation, `/props`, router `/models/load|unload`,
`/tools`, `return_progress`, the stop-reasoning control endpoint and `continue_final_message`
(behaviors documented in goooeee's `docs/PLAN.md` §9–10).

### 5.2 Discovery
1. **Bonjour** (`NWBrowser`) for `_http._tcp` and any types engines advertise (survey in M2).
2. **Scan Network** (opt-in): the Wi-Fi interface's IPv4 /24 × ports 8080, 8000, 1234, 11434,
   8081, 8001, 8082, 5001, with about 64 concurrent probes and a 300 ms timeout. Results appear
   live. Engine detection: `/props` → llama.cpp, `/version` → vLLM, `/api/tags` → Ollama,
   otherwise generic.
3. **Host scan**: the user enters a host, and the app probes the known ports on it.
4. Recent hosts are remembered.

### 5.3 Streaming
`URLSession.bytes(for:)` and our own SSE parser on a background actor. Reasoning splitting is safe
across chunk boundaries (fields, tags, start-inside, Harmony). Tool-call delta assembly,
`stream_options.include_usage`, cancellation that keeps partial output, per-server timeout
(default 10 minutes).

### 5.4 Background generation
| Situation | Behavior |
|---|---|
| The app goes to the background mid-stream | `beginBackgroundTask` keeps it running for the time iOS allows |
| Long replies / agentic loops | **`BGContinuedProcessingTask`** (iOS 26). Spike in M5 to confirm it suits network streams |
| While generating in the background | **Live Activity**: model, "Generating… 412 tok · 38 t/s", Stop (App Intent) |
| Finished in the background | A local notification that opens the chat |
| Tool permission needed in the background | An actionable notification (Allow Once / Deny) |
| iOS stops the stream anyway | The message is marked **Interrupted**, with *Continue* (where supported) and *Retry* |

---

## 6. Transcript and performance

goooeee's main lesson: streamed Markdown through SwiftUI `Text` is the bottleneck.

- **Plan A**: a `UICollectionView` (list layout, diffable data source) in
  `UIViewControllerRepresentable`. There is **one cell per block** (user message, thinking, text
  segment, code, table, tool call, stats). A stream only changes the last cell. TextKit 2
  `UITextView` cells, with cached heights per (block, version, width).
- **Frame-paced pump** (`CADisplayLink`) appends new text to the last cell at most once per frame.
- Incremental Markdown (finished blocks frozen, only the open tail re-parsed); code highlighted
  off the main thread when the fence closes; math (SwiftMath) cached; paging of about 50 rows,
  loading the last screen first.
- **Spike in M1**: Plan A against a pure SwiftUI `List`/`LazyVStack` on iOS 26. SwiftUI is chosen
  only if it meets every budget.

| Budget (iPhone 15 Pro-class, 120 Hz) | Target |
|---|---|
| Streaming 300 tok/s of mixed Markdown/code/tables | No dropped frames; main thread < 40% |
| Scrolling a 1,000-message / 1 M-character chat | No dropped frames |
| Opening that chat | First screen < 200 ms |
| Memory for that chat | < 200 MB |
| Cold launch | < 1 s |

---

## 7. MCP and tools

- **Transports**: Streamable HTTP and legacy SSE. Header secrets are stored in the Keychain.
- **Server list** (Settings → Tools & MCP): status, connection log, info, capability badges,
  tools; reconnect with backoff (1 s → 30 s); handshake timeout 10 s, tool timeout 300 s.
- **`mcpServers` JSON import** from Files / clipboard / share sheet. Stdio entries are shown as
  unsupported, with the alternatives (an HTTP bridge, or llama-server
  `--mcp-servers-config` + server tools).
- **Per-workspace (per-model) tool selection**. Tools are only sent when the model supports tool
  calls.
- **Agentic loop**: permission card, progress, cancel, max turns then "Continue?", steering,
  agentic totals, tool call log.
- **Prompts** (`/`) with an argument form; **resources** (`@`) with a browser and preview;
  **elicitation** (form sheet); **sampling** (approval sheet; it uses the requesting
  workspace's model); logging. No roots (there is no local working directory).

---

## 8. iOS-native behavior checklist

- **Liquid Glass**: system bars, `safeAreaBar` composer, standard materials.
- **Dynamic Type** everywhere (tested up to AX5), Dark Mode, increased contrast, accent color.
- **VoiceOver**: one element per message, with custom actions (Copy, Regenerate, Edit,
  Previous/Next Branch). Streaming announcements are rate-limited. Reduce Motion is respected.
- **Haptics** for send, copy (✓), tool approval and errors.
- **Swipe actions**, **context menus with previews**, **ShareLink**, **drag & drop** (iPad).
- **Keyboard (iPad)**: ⌘N new chat · ⌘K search · ⌘. stop · ⌘R regenerate · ⌘E edit last ·
  ⌘[ / ⌘] branches · ⌥⌘I inspector · ⌘+/−/0 text size · ⌘, settings · ⌘⌫ delete chat ·
  ⌃⌘1…9 jump to the Nth model. All appear in the **iPadOS menu bar** via `.commands`.
- **State restoration** (`SceneStorage`): workspace, chat, scroll position, inspector, draft.
- All size classes: iPhone portrait/landscape, iPad Split View / Slide Over / resizable windows.
- **App Intents / Shortcuts**: "Ask *model on server*" (a workspace entity), "New chat with
  *model*", "Stop generating". Opt-in Spotlight indexing of chat titles.
- **Share Extension**: text, URL, image or PDF → pick a model → a new chat with it attached.
- `PrivacyInfo.xcprivacy`; no analytics; messages go only to the user's server.

---

## 9. Architecture

```
SwiftUI views + UIKit transcript                 (main actor, no I/O)
   │ intents                 ▲ @Observable stores (≤10 Hz) + frame-paced text pushes
   ▼                         │
Stores (@MainActor @Observable): AppStore, ModelsStore (workspaces by server), ChatStore,
  ServerStore, MCPStore, SettingsStore, DiscoveryStore, BackgroundGenerationCoordinator
   │ async                   ▲ AsyncStreams
   ▼                         │
GueeeKit (Swift package; actors, Sendable values, no UI):
  GueeeCore        models, providers, SSE, reasoning, metrics, settings resolver, profiles,
                   persistence, chat engine + agentic loop, tester, curl, discovery
  GueeeMarkdown    incremental parser, highlighter, math protection, code file names
  GueeeMCP         host, Streamable HTTP + SSE transports
  GueeeTranscript  row model, diffing, paging
```

### Repository layout (`alex0com/gueee`)
```
gueee/
├── project.yml                    # XcodeGen spec
├── LocalModelChat.xcodeproj/      # generated, committed
├── Config/                        # Shared.xcconfig, Signing.xcconfig, Local.xcconfig.example
├── App/
│   ├── LocalModelChatApp.swift    # scenes, commands (menu bar)
│   ├── Navigation/                # split view, Models list, chat list, restoration
│   ├── Chat/  Composer/  Inspector/  Transcript/ (UIKit)
│   ├── Servers/                   # editor, test, curl, discovery, onboarding
│   ├── MCP/  Settings/  Help/
│   ├── Services/                  # Keychain, attachments, background/Live Activity, notifications
│   └── Resources/                 # Info.plist, PrivacyInfo.xcprivacy, assets, entitlements
├── Extensions/
│   ├── ShareExtension/
│   └── GenerationActivity/        # widget extension for the Live Activity
├── Packages/GueeeKit/             # Sources + Tests (Swift Testing, fixtures)
├── Tools/MockServer/              # scripted OpenAI-compatible server (Python)
├── Tools/MockMCP/                 # HTTP MCP test server
├── .github/workflows/ci.yml       # package tests on Linux; app build on macOS on demand
├── README.md  LICENSE
└── docs/PLAN.md                   # this plan
```

### How goooeee is used
goooeee stays untouched. For each `GueeeKit` module we either **port** goooeee's design (and,
its MIT-licensed code, copied into Local Model Chat and adapted) or **rewrite** it from goooeee's docs
and tests. Either way, nothing in Local Model Chat imports, links to or references goooeee at
build time.

| Area | Reference in goooeee | Notes for Local Model Chat |
|---|---|---|
| Providers, SSE, reasoning, stream accumulator, metrics, tester, curl, chat engine, tool router | `GoooeeeCore` | No `ShellEnvironment`; platform `.iOS(.v26)` (+ `.macOS` so tests run on a Mac) |
| Settings resolver, profiles JSON | `GoooeeeCore/Settings`, `Resources/model-profiles.json` | "Workspace" layer = this model on this server |
| Persistence | `AppDatabase` (GRDB, FTS5) | New schema (§10); App Group container |
| Markdown, highlighter, math protection | `GoooeeeMarkdown` | Unchanged in purpose |
| MCP | `GoooeeeMCP` | HTTP + SSE only; no process transport |
| Transcript row model | `GoooeeeTranscript` | UI-independent |
| SSE fixtures, mock servers | `Tests/.../Fixtures`, `Tools/` | Needed for tests in Local Model Chat |
| UI | `App/` (AppKit, SwiftTerm) | **Not reused.** Everything is rebuilt for iOS |

Third-party packages (all support iOS): GRDB, swift-markdown, MCP Swift SDK, SwiftMath, swift-log.

---

## 10. Persistence and data

| Table | Key columns |
|---|---|
| `connection` | id, name, engine, apiStyle, baseURL, apiPrefix, headers, profileID, defaultsPolicy, sampling/thinking/systemPrompt/extraJSON, capability overrides, timeout, lastTest (secrets in Keychain) |
| `workspace` | id, connectionID, modelID, **UNIQUE(connectionID, modelID)**, overrides JSON, tools JSON, sortIndex, lastOpenedAt, createdAt (no name, window, cwd or terminal state) |
| `conversation` | id, workspaceID, title, pinned, currentLeafID, overrides JSON, tools JSON, draft, preview, createdAt, updatedAt, deletedAt |
| `message` | id, conversationID, parentID, role, blocks JSON, toolCalls JSON, toolCallID, metrics JSON, state, modelID, createdAt |
| `attachment` | id, messageID, kind, name, mime, data |
| `mcp_server` | id, name, transport (http/sse), config JSON, enabled |
| `tool_grant` | workspaceID, scope (tool/server), key |
| `tool_call_log` | per-call audit entries |
| `message_fts` | FTS5 over message text and titles |

- Cascades: deleting a connection soft-deletes its workspaces' chats (→ Recently Deleted) and then
  removes the workspaces. Recovering a chat re-creates its workspace if needed (the unique pair
  makes this safe).
- Streaming writes are batched (at most one per second). Reads are paged from the active leaf.
- Keychain: `kSecAttrAccessibleAfterFirstUnlock` (so background completion works); iCloud
  Keychain sync optional.
- **Sync**: local only in v1. v2: CloudKit, starting with servers, profiles and settings,
  then chats. The (connection, model) key makes workspaces easy to merge across devices.
- Export/import: full JSON, server JSON, `mcpServers` JSON.

---

## 11. Security and App Store

- The narrowest ATS exception that works (§2.3), with a Review note: "client for user-configured,
  self-hosted servers; provides no models".
- The Local Network prompt only appears when the user starts discovery or connects to a LAN host.
- Tool calls need permission by default; grants can be revoked; tool call log.
- A demo endpoint for App Review (hosted mock or an API key), to decide before submission.

---

## 12. Milestones

| # | Milestone | Scope | Done when |
|---|---|---|---|
| **M0** | Scaffold in `gueee` | XcodeGen project, xcconfigs, App Group, Info.plist (ATS, local network, Bonjour), privacy manifest, empty `GueeeKit` with test targets, MockServer, CI, README, `docs/PLAN.md` | A fresh clone builds and runs in the iPhone and iPad simulators; Linux CI green |
| **M1** | Core + transcript spike | Providers, SSE, reasoning, chat engine, persistence (new schema); UIKit transcript with frame pump; SwiftUI comparison; perf harness | §6 budgets met on a real iPhone; decision recorded |
| **M2** | Servers, models, navigation | Onboarding, LAN discovery, server editor, Keychain, Test, curl; Models list (workspaces by server, auto-create, remove, reorder), split view, title menu, restoration | First launch → chatting with llama.cpp on a Mac over Wi-Fi in < 1 min; picking a second model makes a second workspace and never a duplicate |
| **M3** | Chat essentials | Composer, Markdown/code/math, copy, stop, stats footer + prompt progress, swipe delete/pin, Recently Deleted, search | Usable daily on iPhone and iPad |
| **M4** | Thinking, profiles, inspector | Reasoning (all formats), Stop thinking, Thinking menu, profiles, resolver with source badges, inspector/sheet | Qwen3, gpt-oss, DeepSeek-style and GLM correct on ≥ 3 engines |
| **M5** | Branching, actions, background | Tree, edit/regenerate/continue, branches, Select Text, context menus, Continue with Another Model; background task + `BGContinuedProcessingTask` spike, Live Activity, notifications, Interrupted state, "model not on server" state | Locking the phone mid-reply finishes or recovers cleanly |
| **M6** | Attachments | PhotosPicker, camera, Files, paste, drag & drop, PDFs, vision gating, downscaling | Vision chat on llama.cpp (mmproj), mlx-vlm, vLLM |
| **M7** | Tools & MCP | HTTP/SSE MCP, logs, JSON import, per-model tools, agentic loop, permission cards, `/` prompts, `@` resources, elicitation, sampling, llama.cpp `/tools` | A multi-step tool task completes from an iPhone |
| **M8** | iPad & keyboard | Multiple windows, menu bar commands, shortcuts, pointer, drag out | Full keyboard-only flow on iPad |
| **M9** | System integration | Share Extension, App Intents/Shortcuts, Spotlight, haptics | Share a photo from Photos into a chat |
| **M10** | Anthropic | Anthropic provider checks (thinking, images, tools) | Thinking chat on Anthropic |
| **M11** | Release | Accessibility audit, perf pass, Help, App Store assets, TestFlight | App Store submission |

**Build note**: the cloud container runs Linux. `GueeeKit` can be written and tested there (as
goooeee's package was), but the app target needs Xcode on a Mac. Each milestone ends with a Mac
build: you run it, or a session attached to your Mac does.

---

## 13. Testing

- **GueeeKit (Swift Testing)**: SSE, reasoning at every chunk boundary, incremental Markdown,
  settings resolution, curl, metrics, branches, MCP over HTTP, discovery parsing, the
  **workspace uniqueness rules** (auto-create, no duplicates, recover after delete, connection
  cascade), and interruption states.
- **Simulator** reaches the Mac's `127.0.0.1`, so MockServer works there without network setup.
  Devices use the Mac's LAN IP.
- **UI tests**: onboarding, add second model, new chat, stream + stop, swipe delete + recover,
  branches, tool permission, inspector on iPhone (sheet) and iPad (column).
- **Performance**: signpost hitch metrics, memory and launch on device. **Accessibility**: audit
  and Dynamic Type snapshots (default, AX5).

---

## 14. Risks

| Risk | Mitigation |
|---|---|
| Users can't reach their server (127.0.0.1 binding, firewall, subnet) | Discovery, specific error text, Help topic, Test runner |
| iOS kills long generations | Background task, `BGContinuedProcessingTask` spike, Interrupted + Continue, stream resume later |
| ATS / App Review | Narrowest exception, Review notes, HTTPS for remote |
| Transcript performance on older iPhones | UIKit/TextKit 2, measured in M1; plain text while streaming on low-power devices |
| Text selection in a cell-based transcript | Select Text sheet; spike in-cell selection in M5 |
| Per-model workspaces feel fragmented when users try many models | Only added models are listed; easy Remove; Continue with Another Model; search across all |
| Stdio-only MCP servers | Clear import message; llama.cpp server tools; HTTP bridges |
| No Mac in cloud sessions | Package-first development, Linux CI, a Mac build per milestone |

---

## 15. After v1
iCloud sync, stream resume, Mermaid, voice input/mode, OpenAI Responses API, side-by-side model
comparison, SSH tunnel / remote server start, widgets, visionOS.

---

## 16. Decisions

| Question | Decision |
|---|---|
| Copy goooeee's code? | Yes. `GoooeeeKit` was copied into `Packages/GueeeKit` and adapted; goooeee is otherwise reference only |
| Where the code lives | `alex0com/gueee`, pushed to `main` |
| App name | **Local Model Chat**, Home Screen name LocalModel (called GUeeeChat until December 2026; placeholder bundle ID `local.localmodelchat.app` until the team is set) |
| Building and signing | Code is written in the cloud container; the owner's Mac (Xcode, developer account) finishes what doesn't compile or run |
| Minimum OS | iOS / iPadOS 27 |
| Sync | Local only for now |
| v1 cuts | Custom model chat templates are removed. The owner's newer local goooeee changes are to be reviewed later |

## 17. Status

See `docs/HANDOFF.md` for what is built, what was verified, and what to check first on the Mac.
