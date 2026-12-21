<p align="center">
  <img src="docs/brand/mark-coral-512.png" width="112" height="112" alt="NotchClip logo: a coral orb with the notch bitten out">
</p>

# NotchClip

Your MacBook notch, now a clipboard history. Free, private, native Swift.

[![Demo: opening the panel from the notch, searching for "invoice" and copying the result, then picking four screenshots with Shift-click and Command-click and dragging them onto the desktop as separate files](docs/demo-hero.gif)](https://github.com/AvnishR4j/notchclip/blob/main/docs/demo.mp4)

<sub>Click for the sharper 60 fps video. The demo is drawn from the app's own views and animation timings, with made-up items.</sub>

## Features

- **Hover to open.** Move the pointer to the notch and everything you copied is there: text, links, images, files and screenshots. Move away and it slips back into the notch.
- **Type to search.** Finds text, links, file names, the source app, and words inside images and screenshots.
- **Click to copy, or drag** a card into another app.
- **Take several at once.** Shift-click picks a range, Command-click picks single cards. Then drag any of them to take them all, as separate files. Command-A picks everything shown, Command-C copies the picks.
- **Pin** what you use often, and filter by type with one click.
- **Clear everything unpinned** in one click, with 5 seconds to undo.
- **Keyboard control:** arrows to move, Return to copy, ⌘⌫ to delete, Esc to close.
- **Opens at login,** so it's there after every restart. Switch it off with **Open at Login** in the menu bar icon's menu, and it stays off. It uses macOS's own Login Items, with no background helper.
- **Check for Updates…** in the menu bar icon's menu opens the download page in your browser.

![The NotchClip panel open under the MacBook notch, showing a text note, a screenshot, a link and an image](docs/hero.png)

## Privacy

- **No internet access.** The app runs in the macOS sandbox without the network permission, and contains no network code. See [the entitlements](Resources/NotchClip.entitlements).
- **Everything stays on your Mac.** History is a JSON file plus images in the app's own container, `~/Library/Containers/com.avnishraj.notchclip`. It is not encrypted by the app.
- **Text recognition runs on your Mac,** using Apple's Vision framework.
- Passwords copied from the Passwords app or Keychain Access, and items that password managers mark as private, are never saved. Other text that looks like a password or card number is saved but always shown masked, and left out of search. Detection is a best guess and can miss things.
- No analytics, no accounts, no third-party code.

## Download

**[Download the latest release](https://github.com/AvnishR4j/notchclip/releases/latest)**

Needs macOS 15.4 or later, on Apple silicon or Intel. It's best on a MacBook with a notch; other Macs get a small black pill at the top of the screen. So far it has only been tested on an Apple silicon MacBook Pro running macOS 27, so reports from other Macs are welcome.

### Install

1. Open the DMG and drag NotchClip to Applications.
2. Double-click NotchClip. macOS blocks it the first time. Click **Done**.
3. Open **System Settings > Privacy & Security**, scroll to **Security**, and click **Open Anyway** next to NotchClip. Confirm.

You only do this once. The warning appears because NotchClip isn't notarized, which needs a paid Apple Developer account. If you'd rather not bypass it, build the app yourself from this code. More help is in [INSTALL.md](dist/INSTALL.md).

Please download only from this repository's releases page.

What changed in each version is in the [changelog](CHANGELOG.md).

## Build from source

You need Swift 6.2 or later. The Command Line Tools are enough; Xcode is optional.

```bash
scripts/build-app.sh
open build/NotchClip.app
```

`scripts/package.sh` also makes the DMG, the ZIP and their checksums in `dist/`.

The build is signed ad hoc, so macOS may ask for clipboard or folder access again after you rebuild.

## Tests

```bash
scripts/test.sh
```

After a build, the app binary has a few developer options:

| Option | What it does |
|---|---|
| `--self-test` | Checks capture, screenshots, thumbnails and text recognition, using a private clipboard |
| `--bench` | Measures opening, closing and search speed with 500 sample items |
| `--check-close [folder]` | Measures, on every screen refresh, anything the closing panel would leave visible outside the notch |
| `--login-status` | Shows whether this copy of the app opens at login |
| `--check-drag` | Picks and drags cards in the panel with sample items |
| `--render-preview <folder>` | Draws the panel with sample data to PNG files |
| `--render-media <folder>` | Draws the launch images |
| `--render-demo <folder>` | Draws the frames of the demo above; `scripts/encode-video.swift` and `scripts/make-gif.swift` turn them into the MP4 and GIF |

## Project structure

| Path | Contents |
|---|---|
| `Sources/NotchClipCore` | Logic with no UI: items, filters, history rules, sensitive-text detection |
| `Sources/NotchClip` | The app: notch panel, views, clipboard and screenshot watchers, storage, settings |
| `Tests/NotchClipCoreTests` | Unit tests |
| `Resources` | Info.plist, entitlements and app icon |
| `scripts` | Build, test, packaging, icon and video scripts |
| `dist` | Install guide, landing page and release checksums |

The views use `State(initialValue:)` instead of `@State`, and history is JSON instead of SwiftData. Both keep the project buildable without Xcode, whose macro plugins those need.

## Contributing

Bug reports and pull requests are welcome. See [CONTRIBUTING.md](CONTRIBUTING.md).

## License

[MIT](LICENSE) © 2026 Avnish Raj. You can use, change and share it, as long as you keep the copyright notice.
