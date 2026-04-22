# Vodex

Vodex is a macOS 14+ menu bar dictation app that uses your existing Codex subscription. Hold a shortcut, speak, release, and Vodex sends the recording to the current ChatGPT/Codex transcription backend and pastes the returned text into the focused field.

## What It Does

- Lives only in the macOS menu bar.
- Uses a configurable global shortcut for hold-to-talk dictation.
- Captures microphone audio, uploads a normalized WAV file, and pastes the transcript back into the active app.
- Reads the local Codex login from `~/.codex/auth.json`.

## Requirements

- macOS 14 or newer
- Apple Silicon Mac
- [Codex](https://github.com/openai/codex) installed locally
- An active Codex login:

```bash
codex login
```

- These macOS permissions granted to Vodex:
  - Microphone
  - Input Monitoring
  - Accessibility

## Current Scope

Vodex v1 is intentionally narrow:

- Hold-to-talk only
- Paste-only insertion
- No history, prompt cleanup, or screen context
- No official OpenAI API fallback

Unsupported targets include secure text fields, password inputs, remote desktops, VMs, raw-mode terminals, and editors that block synthetic paste.

## Build

Open `Vodex.xcodeproj` in Xcode, or build from Terminal:

```bash
xcodebuild -project Vodex.xcodeproj -scheme Vodex build
```

Run tests:

```bash
xcodebuild -project Vodex.xcodeproj -scheme Vodex test
```

## Release

The project includes a release DMG script:

```bash
./Scripts/build-release-dmg.sh
```

That script expects Developer ID signing and notarization environment variables. Read the script before using it for distribution.

## Project Layout

- `App/` app lifecycle and scene wiring
- `Sources/` app services, onboarding, settings, capture, auth, and paste flow
- `Tests/` unit tests for auth parsing, backend behavior, hold key logic, and session flow
- `Scripts/` release packaging helpers

## Notes

Vodex currently depends on a private backend contract that can change without notice. The app contains compatibility checks and can disable transcription for the session if the backend stops matching the expected behavior.

## License

MIT
