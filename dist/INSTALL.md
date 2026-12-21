# Installing NotchClip 1.0.4

NotchClip keeps your clipboard and screenshot history in a black panel that grows out of your MacBook's notch. It is free.

These steps take about two minutes. You only have to do the "Open Anyway" part once.

---

## 1. Install

1. Double-click **NotchClip-1.0.4.dmg** (in your Downloads folder) to open it.
   If you downloaded **NotchClip-1.0.4.zip** instead, double-click it and skip to step 3 with the NotchClip app it unpacks.
2. A window appears. Drag the **NotchClip** icon onto the **Applications** folder.
3. Eject the disk: in the Finder sidebar, click the eject button next to **NotchClip**, or drag it to the Trash in the Dock.

## 2. Open it the first time

NotchClip is not notarized by Apple (that needs a paid Apple Developer account), so macOS blocks it the first time. This is expected. Here is how to allow it:

1. Open your **Applications** folder and double-click **NotchClip**.
2. macOS shows a message saying it can't verify the developer, or that NotchClip was blocked.
   Click **Done**. (Do **not** click Move to Trash.)
3. Open **System Settings** (Apple menu > System Settings).
4. Click **Privacy & Security** in the sidebar.
5. Scroll down to the **Security** section. You will see a message about NotchClip.
6. Click **Open Anyway** next to that message.
7. macOS asks again. Click **Open Anyway**, then enter your Mac password or use Touch ID.

That's it. From now on NotchClip opens normally, like any other app.

### Advanced alternative (Terminal)

If you are comfortable with Terminal, you can skip the steps above by running this once after copying the app to Applications:

```
xattr -dr com.apple.quarantine /Applications/NotchClip.app
```

Then open NotchClip normally.

---

## 3. First-run tips

- **Where do your screenshots go?** NotchClip asks this on first launch.
  - Choose **Clipboard** if your screenshots are copied to the clipboard.
  - Choose **A Folder** if your screenshots are saved as files (for example, on your Desktop), then pick that folder.
- **"Allow pasting?"** If macOS asks whether NotchClip may paste from other apps, choose **Allow**. This is how it reads your clipboard. Nothing leaves your Mac.
- **Where is it?** NotchClip lives in the menu bar at the top of the screen. It has no Dock icon.
- **How to use it:** move your pointer to the notch and the panel opens. Move away and it slips back into the notch. Click a card to copy it again, or drag a card into another app. To take several, Shift-click or Command-click them, then drag any of them. Start typing to search.
- **Starts automatically:** NotchClip opens by itself when you log in, so it's there after every restart. To stop that, click the menu bar icon and untick **Open at Login**. It stays off.

No notch? On Macs without a notch, NotchClip shows a small black pill at the top centre of the screen instead. Hover it the same way.

---

## 4. Uninstall

1. Click the NotchClip icon in the menu bar, untick **Open at Login**, then choose **Quit**.
2. Drag **NotchClip** from your Applications folder to the Trash.
3. Optional: to also delete your saved history, delete this folder:
   `~/Library/Containers/com.avnishraj.notchclip`
   (In Finder, choose Go > Go to Folder and paste the path.)

---

## Privacy

- NotchClip has **no internet access at all**. The app does not have permission to use the network.
- It is sandboxed by macOS, and everything it saves stays on your Mac.
- Text inside images and screenshots is recognised on your Mac using Apple's built-in Vision framework.
- Things that look like passwords or card numbers are hidden until you hover over them.
- Items that password managers mark as private are never saved.
- In Settings you can set a history limit and have old items cleared automatically.

---

## Requirements

- macOS 15.4 (Sequoia) or later
- A Mac with Apple silicon or an Intel processor
- Works best on MacBooks with a notch. Other Macs get a small black pill at the top centre of the screen instead.

---

NotchClip is free and open source under the MIT License. Made by Avnish Raj.
Source code and downloads: https://github.com/AvnishR4j/notchclip
