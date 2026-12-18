# NotchClip

A macOS menu bar app that keeps your clipboard and screenshot history in a black panel that grows out of the MacBook notch. Everything stays on your Mac: sandboxed, no network access, built only with Apple frameworks and no third-party code.

## Using it

- Move the pointer onto the notch: after a moment the panel opens. Move away and it closes. Escape closes it too.
- Click a card to copy it back to the clipboard. Drag a card into another app to drop it there.
- Hover a card for its buttons: copy, pin, show in Finder (images, screenshots, files) and delete.
- The panel shows only your items. Three small icons sit beside the notch: search on the left, filter and clear on the right.
- Just start typing (or click the magnifier) to search text, links, file names, the source app, and words inside images and screenshots. Esc clears the search; Esc again closes the panel.
- The filter icon opens a row of icons: All, Text, Links, Images, Screenshots, Files. The row stays open while you switch between them (tap the chosen one again for All); click the filter icon again to hide it. The × clears everything that isn't pinned, with 5 seconds to undo.
- Keyboard: arrow keys move the selection, Return copies it, ⌘⌫ deletes it, Esc closes.
- Hover a card to see when and where it came from, plus copy, pin and delete buttons.
- Things that look like passwords or card numbers are masked until you hover. Items that password managers mark as private are never saved.
- The menu bar icon has Show History, Settings… and Quit.

On first launch NotchClip asks where your screenshots go. Choose Clipboard if macOS copies them to the clipboard: they are then saved as Screenshots (recognised by the "Screenshot" marker macOS puts in them) with searchable text, and no folder is needed. Choose A Folder if they're saved as files. If macOS shows a paste prompt for NotchClip, choose Allow Paste. NotchClip only shows its clipboard-access guide when macOS asks each time or has blocked it.

## Build and run

Runs on macOS 15.4 or later, on Apple silicon and Intel Macs (universal binary). Building needs Swift 6; the Command Line Tools are enough.

```bash
scripts/build-app.sh
open build/NotchClip.app
```

The script builds a release binary with Swift Package Manager, assembles `build/NotchClip.app` and signs it ad hoc with `Resources/NotchClip.entitlements` (app sandbox, read-only access to folders you choose, and bookmarks to keep that access; no network).

## Tests

```bash
scripts/test.sh
```

`.build/release/NotchClip --bench` measures hover-to-open time, frame timing at the display's refresh rate, close time and search typing, using 500 sample items in a temporary history (your real history isn't touched; the panel shows at the notch for a few seconds).

Unit tests for the history rules, duplicate handling, auto-clear, search and sensitive-text detection (Swift Testing).

```bash
.build/release/NotchClip --self-test
```

Runs clipboard capture against a private pasteboard and a throwaway folder (your real clipboard and history are not touched), plus screenshot watching, thumbnails and text recognition.

`build/NotchClip.app/Contents/MacOS/NotchClip --diagnostics` prints the clipboard access state and how many items history holds (no contents).

`.build/release/NotchClip --render-preview <folder>` draws the island and panel with sample data into PNG files.

## Layout

- `Sources/NotchClipCore`: pure logic (items, filters, history rules, sensitive detection), unit tested.
- `Sources/NotchClip`: the app (AppKit panel, SwiftUI views, watchers, storage, settings).
- `Resources`: Info.plist and entitlements.

History is stored as JSON in the app's container (`~/Library/Containers/com.avnishraj.notchclip`), with copied images saved as PNG files beside it.

## Notes

- SwiftData isn't usable with only the Command Line Tools (its macro plugin ships with Xcode), so history is a JSON file instead.
- For the same reason the views use `State(initialValue:)` instead of the `@State` attribute.
- Xcode will be needed for proper signing with a Developer ID, notarization and distribution. The ad-hoc signature changes with each build, so after rebuilding macOS may ask again for clipboard access and the screenshots folder.

## Release

`dist/` holds the 1.0 release: `NotchClip-1.0.dmg` and `NotchClip-1.0.zip` (built with `scripts/build-app.sh`, then `hdiutil` and `ditto`; not kept in git), `SHA256SUMS.txt`, `INSTALL.md` for people downloading it, `LAUNCH-POST.md`, and `site/index.html`, a self-contained landing page. The app icon is drawn by `scripts/make-icon.swift`. NotchClip is free to use under the terms in `LICENSE`.
