# NotchClip

A small macOS menu bar app that will keep your clipboard and screenshot history in a panel around the MacBook notch. Everything stays on your Mac: no network code, sandboxed, built only with Apple frameworks.

Status: Milestone 1 (project setup). The app launches with a menu bar icon and a Quit item; the features are placeholders.

## Build

Needs macOS 26 or later and Swift 6 (Command Line Tools are enough for now).

```bash
scripts/build-app.sh
open build/NotchClip.app
```

The script builds with Swift Package Manager, assembles `build/NotchClip.app` and signs it ad hoc with `Resources/NotchClip.entitlements`.

## Later

Xcode will be needed for proper signing (a real Developer ID, notarization) and distribution. The `Sources`, `Resources` layout is meant to move straight into an Xcode project.
