# TestFlight: adding public (external) testers

What App Store Connect asks for, and text you can paste. Internal testers (people on your App
Store Connect team) need none of this; external testers (anyone, by email or public link) do,
and the first build they get goes through **Beta App Review** (usually within a day).

Where: **App Store Connect → Apps → Local Model Chat → TestFlight**.

## 0. Upload a build

```sh
Tools/testflight.sh              # archive (Release) and upload; the build number is the date and time
Tools/testflight.sh --no-upload  # archive and export build/testflight/LocalModelChat.ipa only
```

It needs `Config/Local.xcconfig` with your team and the bundle ID of the App Store Connect app
(`com.alexbirkovsky.LocalModelChat`), and Xcode signed in to the team's account (or an App Store
Connect API key in `ASC_KEY_PATH`, `ASC_KEY_ID` and `ASC_ISSUER_ID`). The build appears under
TestFlight after processing (usually 5–30 minutes).

The App ID needs the **Increased Memory Limit** and **Extended Virtual Addressing** capabilities
(Certificates, Identifiers & Profiles → Identifiers). Automatic signing adds them; check there if
the archive complains about the entitlements.

---

## 1. Test Information (left sidebar → Test Information)

Filled in once; applies to all builds.

### Beta App Description (required)

> Local Model Chat is a chat app for AI models that run on your iPhone or iPad, on your own
> computer, or in a cloud API.
>
> On the device: download an open-weight model (Qwen3.5, Gemma 4, LFM2.5 and more, run with
> MLX) or use Apple's on-device model, and chat with nothing leaving the phone. On a server: add
> any OpenAI-compatible server on your network (LM Studio, llama.cpp, vLLM, Ollama…), OpenAI,
> Anthropic or OpenRouter. Replies stream with thinking, Markdown, code and math; image models
> make and edit images; MCP servers give models tools.
>
> To start: under On This iPhone, tap Get Models… and download Qwen3.5 2B (1.7 GB), or Qwen3.5
> 0.8B (630 MB) for a quick test. Or tap Add Server… and enter your server's address.
>
> The model library shows which models fit this device; most need an iPhone with 8 GB of
> memory or more (iPhone 15 Pro or later).

### Feedback Email (required)

Where tester feedback goes: **your email address**.

### Marketing URL (optional)

> https://github.com/alex0com/LocalModelChat

### Privacy Policy URL (required for external testing)

> https://github.com/alex0com/LocalModelChat/blob/main/docs/PRIVACY.md

(Works once `docs/PRIVACY.md` is on the `main` branch and the repository is public.)

### Beta App Review Information

| Box | What to enter |
|---|---|
| First name / Last name | Your name |
| Phone number | A number Apple can reach you at during review |
| Email | Your email |
| Sign-in required | **No** (the app has no accounts); leave the demo account fields empty |
| Review notes | Paste the text below |

**Review notes:**

> Local Model Chat is a chat client for AI models. No account or sign-in is needed.
>
> How to test without a server: tap Cancel on Connect to a Server, then under
> "On This iPhone" tap Get Models… and download "Qwen3.5 0.8B" (630 MB, quickest) or
> "Qwen3.5 2B" (1.7 GB, better). Tap the model and ask a question; the reply is generated on
> the device. On a device with Apple Intelligence turned on, "Apple On-Device Model" works with
> no download.
>
> Servers: the app also connects to OpenAI-compatible servers the user runs (for example on a
> Mac on the same network) or to cloud APIs with the user's own API key (OpenAI, Anthropic).
> The Local Network permission is used only to reach such servers.
>
> The app uses the Increased Memory Limit entitlement to run language models on the device.
> Models are downloaded from Hugging Face. No data is collected; see the privacy policy.

### License Agreement (optional)

Leave it on Apple's standard EULA. (The source is MIT-licensed; that doesn't need to go here.)

---

## 2. Each build: What to Test

Shown to testers in the TestFlight app. Set it when you add a build to the external group
(or on the build's page → Test Details).

Version 0.1.0:

> First public build. Try: download an on-device model (Get Models…) and chat with it; add a
> server you run (LM Studio, llama.cpp, Ollama…) or a cloud API; open a chat's settings (ⓘ) to
> change thinking, sampling and the system prompt; keep models in a folder you choose
> (Get Models… → Storage). Send feedback with screenshots from the TestFlight app.

---

## 3. External group and public link

**TestFlight → External Testing → + (New Group)**

| Box | What to enter |
|---|---|
| Group name | e.g. `Public` |
| Builds | Add the latest build; this submits it for Beta App Review |
| Testers | Add by email, **or** turn on **Public Link** |
| Public link: tester limit | Optional cap (1–10,000), e.g. 100 to start |
| Public link: criteria | Optional: limit to devices and iOS versions (iOS 27+ is required anyway) |
| Feedback | Leave **on** so testers can send screenshots and comments |

The public link (`https://testflight.apple.com/join/…`) works once the build passes Beta App
Review. Put it in the README (the "Try the beta" line at the top) and in the GitHub repository's
About → Website box.

---

## 4. Already handled in the app

- **Export compliance** (encryption): the app uses only the system's HTTPS and declares no
  non-exempt encryption (`ITSAppUsesNonExemptEncryption = false`), so App Store Connect doesn't
  ask.
- **Privacy manifest** (`App/Resources/PrivacyInfo.xcprivacy`): no tracking and no collected
  data; declares the reasons for UserDefaults, file timestamps, disk space and boot time.
- **Permissions**: Local Network (servers on your network), Camera (photos to send to vision
  models), Photos add-only (saving images). Each has its own explanation in `Info.plist`.

## 5. Maybe asked (depends on App Store Connect at the time)

| Question | Answer |
|---|---|
| Age rating questionnaire (App Information) | The models and servers are the user's choice and can generate unfiltered text; answer the AI / user-generated content questions accordingly (this usually gives 17+ or 18+) |
| Content rights (App Information) | The app shows content from models and servers the user chooses; you have the rights to the app's own content |
| App Privacy (data collection) | **Data Not Collected** |
| Category | Productivity (secondary: Utilities) |

---

## Every later build

1. Raise `MARKETING_VERSION` in `Config/Shared.xcconfig` for a new version (the build number
   is set automatically).
2. Run `Tools/testflight.sh`.
3. Add the build to the external group and write **What to Test**.
