# Ivennbee

A tiny personal AI buddy for macOS. A mascot sits on top of every app; click it and a clear-glass, iMessage-style chat opens next to it.

<img src="Resources/icon1024.png" width="160" alt="Ivennbee app icon">

## Features

- **Floating mascot** on all desktops: your own photo (cutout PNG) or a pixel bee. Drag to move.
- **Clear Liquid Glass chat** with iMessage-style bubbles, typing dots, light/dark mode.
- **Attachments:** photos, PDFs and text files (➕ button, drag and drop, or paste with Cmd+V).
- **Screenshot button:** drag-select any area of the screen and send it to the AI.
- **Copy** button on every message.
- **Two free models**, switchable from the right-click menu:
  - Muse Ember 1.1 via [OpenRouter](https://openrouter.ai/keys) (`meta/muse-ember-1.1:free`)
  - Gemini Flash via [Google AI Studio](https://aistudio.google.com/apikey) (`gemini-flash-latest`)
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

Free tiers have limits (OpenRouter `:free` models: 20 requests/min and 50/day without credits). When one runs out, switch models.

## Files

- `Sources/main.swift` — the whole app (AppKit + WebKit, no dependencies)
- `Resources/chat.html` — the chat UI
- `Resources/AppIcon.icns`, `Resources/icon1024.png` — app icon
- `build.sh` — builds the `.app` bundle with `swiftc`
