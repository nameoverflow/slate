# Slate

A minimal, native macOS screenshot, annotation, and screen recording utility built with Swift, AppKit, ScreenCaptureKit, and AVFoundation.

## Features

- **Menu Bar Resident & Dual Global Hotkeys**: Lives quietly in the macOS menu bar (`LSUIElement`), triggered globally via **`⌃⇧A`** for screenshots and **`⌃⇧R`** for screen recording (both customizable in Settings).
- **Unified Selection Layer (Window Highlight + Custom Region)**:
  - Dims the screen and highlights the topmost window under the cursor in real time.
  - **Click** once to select the highlighted window, or **drag** to draw a custom region; adjust with 8 resize handles or drag to move.
  - Minimal flat adaptive floating bar below the selection with side-by-side **Screenshot / Record** actions.
- **Native Hardware-Accelerated Screen Recording**:
  - Powered by `ScreenCaptureKit` (`SCStream`) + `AVAssetWriter` (VideoToolbox H.264, 60fps MP4, even-pixel aligned).
  - Keeps a crisp 1px dashed region indicator outside the capture area (automatically excluded from recorded output).
  - Menu bar smoothly switches to a live `● 00:12` timer; click the timer, press the record hotkey again, or press `Esc` to stop.
  - Automatically saves MP4 to `~/Movies/Slate` and copies the file URL to the clipboard for instant `⌘V` pasting.
  - Minimal flat bottom-right floating card (auto-dismisses after 4.5s, stays on hover) with mini preview, native drag-out, one-click high-quality palette GIF conversion (automatically replacing the clipboard with the GIF), and Reveal in Finder.
- **Floating Annotation Toolbar**:
  - Shapes: Rectangle, Ellipse (`Shift` for circle/square), Arrow (`Shift` for 45° snap)
  - Freehand brush with smooth quadratic curves
  - Inline text annotation with full CJK/IME support (`Enter` to commit, `Shift+Enter` for newline)
  - 7 colors, 3 stroke weights, and step-by-step Undo (`⌘Z`)
- **Quick Export**:
  - **Double-click** the selection, press **`Enter`**, or hit **`⌘C`** / **Screenshot** to copy Retina-resolution output to the clipboard.
  - **`⌘S`** / **Save** to export screenshots as PNG or JPEG.
  - **`Esc`** to cancel selection or stop recording.
- **Launch at Login & Silent Mode**:
  - Built-in **Launch at Login** toggle (`~/Library/LaunchAgents/com.slate.screenshot.plist`) and optional **Hide Menu Bar Icon** mode (reopen `Slate.app` anytime to access Settings; recording timer still appears automatically while recording), with single-instance guard.

## Requirements

- macOS 14.0+ (built & tested on macOS 26.5 / Apple Silicon)
- Swift 6.0+ / Xcode Command Line Tools

## Downloads and releases

Apple Silicon (arm64) packages are published on [GitHub Releases](https://github.com/nameoverflow/slate/releases).
Extract `Slate-macos-arm64.zip` and move `Slate.app` to `/Applications`.
Release builds are ad-hoc signed, without Apple notarization; macOS Gatekeeper may require explicit approval.

The `macOS CI and Release` workflow runs `SlateTests`, builds the app, and verifies
the packaged app on every pull request and push to `main`. Pushing a
`vMAJOR.MINOR.PATCH` tag (for example, `v0.1.0`) runs the same checks and publishes
the ZIP and SHA-256 checksum only after they pass. The tag supplies the bundle
version. Manual workflow runs build the selected ref and publish only when that
ref is a version tag.

## Build & Install

```bash
# Optional: create a persistent local code-signing cert so Screen Recording
# permission survives rebuilds on this Mac:
sh Scripts/setup-local-cert.sh

./build_app.sh
cp -R dist/Slate.app /Applications/
open /Applications/Slate.app
```

Run tests:

```bash
swift run SlateTests
```

Grant **Screen Recording** permission in **System Settings → Privacy & Security → Screen Recording** on first capture.
