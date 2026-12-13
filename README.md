# Ivennbee

A tiny personal AI buddy for macOS. A mascot sits on top of every app; click it and a clear-glass, iMessage-style chat opens next to it.

<img src="Resources/icon1024.png" width="160" alt="Ivennbee app icon">

## Features

- **Floating mascot** on all desktops: your own photo (cutout PNG) or a pixel bee. Drag to move.
- **Clear Liquid Glass chat** with iMessage-style bubbles, typing dots, light/dark mode.
- **Attachments:** photos, PDFs and text files (➕ button, drag and drop, or paste with Cmd+V).
- **Screenshot button:** drag-select any area of the screen and send it to the AI.
- **Copy** button on every message.
- **Voice:** tap the 🎤 in the message box and talk in Telugu, English or a mix (up to 60 s), then tap ↑. The AI listens to the audio itself and shows what it heard under your voice bubble.
- **Two free models**, switchable from the right-click menu:
  - Muse Ember 1.1 via [OpenRouter](https://openrouter.ai/keys) (`meta/muse-ember-1.1:free`)
  - Gemini Flash via [Google AI Studio](https://aistudio.google.com/apikey) (`gemini-flash-latest`)
- **Agent mode:** give it a task ("play Telugu songs on YouTube", "find the cheapest flight page and open it",
  "clean up my Downloads") and it works step by step: opens sites and apps, reads pages and your browser tab,
  looks at the screen, clicks, types, runs commands and AppleScript. Each step shows in the chat.
  Risky actions (click, type, shell, AppleScript, browser scripts) ask **Allow / Allow for this task / Deny** first,
  unless you turn on *Let agent act without asking*. Press ■ to stop.
- **Keys stay in the macOS Keychain** and are never shown on screen.
- **Global shortcut:** Ctrl+Option+Space opens and closes the chat.
- **Start at login** (toggle in the right-click menu).
- Light: about 15–60 MB RAM and near 0% CPU when idle. No local model.

## Build and install

Needs macOS 13+ and the Xcode command line tools (`xcode-select --install`).

```bash
./build.sh            # builds build/Ivennbee.app
./build.sh --install  # also copies it to /Applications and opens it
```

## Use

| Action | How |
| --- | --- |
| Open chat | Click the mascot, press Ctrl+Option+Space, or open the app again |
| Switch model | Right-click mascot → Model |
| Set or change a key | Right-click mascot → Set OpenRouter key… / Set Gemini key… |
| Use your photo | Right-click mascot → Choose my photo… (a transparent-background PNG looks best) |
| Start at login | Right-click mascot → Start at login |

### Agent permissions (macOS asks once)

| For | Turn on |
| --- | --- |
| Talking (voice) | System Settings → Privacy & Security → Microphone → Ivennbee |
| Seeing the screen | System Settings → Privacy & Security → Screen & System Audio Recording → Ivennbee |
| Clicking and typing | System Settings → Privacy & Security → Accessibility → Ivennbee |
| Reading page text in Chrome | Chrome → View → Developer → Allow JavaScript from Apple Events |
| Reading page text in Safari | Safari → Settings → Advanced → Show features for web developers, then Develop → Allow JavaScript from Apple Events |

Rebuilding the app gives it a new ad-hoc signature, so macOS may ask for these again after a rebuild.

Each agent step is one AI request, so a task can use 5–15 requests of your free daily limit.

Free tiers have limits (OpenRouter `:free` models: 20 requests/min and 50/day without credits). When one runs out, switch models.

## Files

- `Sources/main.swift` — the app: mascot, chat window, menus, Keychain
- `Sources/Agent.swift` — agent tools (open, read, screen, click, type, shell, AppleScript)
- `Sources/Voice.swift` — microphone recording for voice messages
- `Resources/chat.html` — the chat UI
- `Resources/AppIcon.icns`, `Resources/icon1024.png` — app icon
- `build.sh` — builds the `.app` bundle with `swiftc`
