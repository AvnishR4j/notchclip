import AppKit
import NotchClipCore

/// `NotchClip --self-test`: runs clipboard capture against a private pasteboard and a
/// throwaway history folder, so the real clipboard and history are never touched.
@MainActor
enum SelfTest {
    static func run() -> Int32 {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("NotchClipSelfTest-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: temp) }
        let suite = "NotchClipSelfTest.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let settings = AppSettings(defaults: defaults)
        let store = HistoryStore(settings: settings, baseURL: temp)
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("com.avnishraj.notchclip.selftest.\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        let watcher = ClipboardWatcher(store: store, pasteboard: pasteboard)

        var failures = 0
        func check(_ condition: Bool, _ label: String) {
            print((condition ? "PASS " : "FAIL ") + label)
            if !condition { failures += 1 }
        }

        func put(_ body: (NSPasteboard) -> Void) {
            pasteboard.clearContents()
            body(pasteboard)
            watcher.poll()
        }

        put { $0.setString("Hello from the self test", forType: .string) }
        check(store.items.first?.kind == .text && store.items.first?.text == "Hello from the self test", "plain text captured")

        put { $0.setString("https://www.apple.com/macbook-pro/", forType: .string) }
        check(store.items.first?.kind == .link && store.items.first?.linkHost == "apple.com", "link captured with host")

        put { $0.setString("hT7#kq2!Lm", forType: .string) }
        check(store.items.first?.isSensitive == true, "password-like text marked sensitive")

        put { $0.setString("4242 4242 4242 4242", forType: .string) }
        check(store.items.first?.isSensitive == true, "card number marked sensitive")

        let before = store.items.count
        put {
            $0.declareTypes([.string, NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")], owner: nil)
            $0.setString("secret-from-password-manager", forType: .string)
        }
        check(store.items.count == before, "concealed item skipped")

        put {
            $0.declareTypes([.string, NSPasteboard.PasteboardType("org.nspasteboard.TransientType")], owner: nil)
            $0.setString("transient", forType: .string)
        }
        check(store.items.count == before, "transient item skipped")

        put { $0.setString("Hello from the self test", forType: .string) }
        check(store.items.count == before && store.items.first?.text == "Hello from the self test", "repeat moved to top, not duplicated")

        let image = NSImage(size: NSSize(width: 40, height: 30), flipped: false) { rect in
            NSColor.systemOrange.setFill()
            rect.fill()
            return true
        }
        put { $0.writeObjects([image]) }
        let imageItem = store.items.first
        check(imageItem?.kind == .image && imageItem?.ownsFile == true, "image captured")
        check(imageItem?.filePath.map { FileManager.default.fileExists(atPath: $0) } == true, "image saved as file")

        let fileURL = temp.appendingPathComponent("notes.txt")
        try? "x".write(to: fileURL, atomically: true, encoding: .utf8)
        put { $0.writeObjects([fileURL as NSURL]) }
        check(store.items.first?.kind == .file && store.items.first?.fileName == "notes.txt", "file captured")

        let count = store.items.count
        if let textItem = store.items.first(where: { $0.kind == .text && $0.text == "Hello from the self test" }) {
            watcher.copyToPasteboard(textItem)
            watcher.poll()
            check(store.items.count == count, "own write not recorded again")
            check(store.items.first?.id == textItem.id, "copied item moved to top")
            check(pasteboard.string(forType: .string) == "Hello from the self test", "copy back wrote text")
        }

        if let imageItem {
            watcher.copyToPasteboard(imageItem)
            check(pasteboard.data(forType: .png) != nil, "copy back wrote image")
        }

        let removed = store.clearUnpinned()
        check(store.items.isEmpty && removed.count == count, "clear removes unpinned")
        store.restore(removed)
        check(store.items.count == count, "undo restores items")

        store.saveNow()
        let reloaded = HistoryStore(settings: settings, baseURL: temp)
        reloaded.load()
        check(reloaded.items.count == count, "history saved and reloaded")

        // Screenshot folder watching, on a temporary folder.
        let shots = temp.appendingPathComponent("Shots", isDirectory: true)
        try? FileManager.default.createDirectory(at: shots, withIntermediateDirectories: true)
        try? Data([0x89, 0x50, 0x4E, 0x47]).write(to: shots.appendingPathComponent("Old screenshot.png"))
        let screenshotWatcher = ScreenshotWatcher(store: store, settings: settings)
        screenshotWatcher.watch(shots, securityScoped: false)
        let pngData = NSBitmapImageRep(data: image.tiffRepresentation!)!.representation(using: .png, properties: [:])!
        try? pngData.write(to: shots.appendingPathComponent("holiday.png"))
        try? pngData.write(to: shots.appendingPathComponent("Screenshot 2026-12-18 at 9.41.00 PM.png"))
        RunLoop.main.run(until: Date().addingTimeInterval(1.5))
        let screenshotItems = store.items.filter { $0.kind == .screenshot }
        check(screenshotItems.count == 1 && screenshotItems.first?.fileName == "Screenshot 2026-12-18 at 9.41.00 PM.png",
              "new screenshot picked up; old file and non-screenshot ignored")
        screenshotWatcher.stop()

        if let path = screenshotItems.first?.filePath {
            var thumb: NSImage?
            Task { thumb = await ThumbnailCache.shared.thumbnail(for: path) }
            RunLoop.main.run(until: Date().addingTimeInterval(1.0))
            check(thumb != nil, "thumbnail created")
        }

        print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
        return failures == 0 ? 0 : 1
    }
}
