# Contributing to Vodex

Vodex is a narrow macOS menu bar app. Contributions are welcome, but changes should stay aligned with the product shape already in the codebase.

## Ground Rules

- Keep v1 focused on fast hold-to-talk dictation.
- Prefer native macOS behavior over custom UI abstractions.
- Do not expand scope casually into chat, prompt editing, history, or broad automation features.
- Treat private backend assumptions as volatile and isolate them behind compatibility checks.

## Local Setup

1. Install Xcode 16+.
2. Install and sign in to Codex:

```bash
codex login
```

3. Build the app:

```bash
xcodebuild -project Vodex.xcodeproj -scheme Vodex build
```

4. Run tests before submitting changes:

```bash
xcodebuild -project Vodex.xcodeproj -scheme Vodex test
```

## Code Expectations

- Keep changes small and easy to review.
- Preserve the existing SwiftUI + AppKit split: long-lived services stay outside the view tree.
- Add tests for auth parsing, backend classification, paste behavior, permission handling, or shortcut logic when those areas change.
- Avoid introducing logging that includes transcript text, raw audio data, cookies, or token material.

## UI Changes

- Match native macOS conventions first.
- Avoid novelty UI in settings and onboarding.
- Recording and transcribing states should feel purposeful, lightweight, and readable at menu bar app scale.

## Privacy and Security

- Never commit local auth files, captured audio, or diagnostic exports.
- Never commit browser cookies, JWTs, or pasted transcripts.
- Keep temporary artifacts out of the repo. Proxyman logs and profiling outputs should stay local.

## Pull Requests

- Explain the user-visible behavior change.
- List the commands you ran to verify the change.
- Call out any permissions, signing, or backend assumptions reviewers should know about.
