import AppKit
import SwiftUI
import ImageIO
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

        for marker in ClipPrivacy.skippedTypes.sorted() {
            put {
                $0.declareTypes([.string, NSPasteboard.PasteboardType(marker)], owner: nil)
                $0.setString("secret-\(marker)", forType: .string)
            }
            check(store.items.count == before && !store.items.contains { $0.text?.contains("secret-") == true }, "\(marker) skipped")
        }

        store.add(ClipItem(kind: .text, sourceAppName: "Passwords", sourceBundleID: "com.apple.Passwords",
                           text: "Dummy-Pass-123!", isSensitive: true, contentKey: "t:dummy"))
        check(store.items.count == before, "item from the Passwords app never added")

        // Purge on load: a history saved by an older version with Passwords items in it.
        let purgeDir = temp.appendingPathComponent("purge", isDirectory: true)
        try? FileManager.default.createDirectory(at: purgeDir, withIntermediateDirectories: true)
        let old = [
            ClipItem(kind: .text, sourceAppName: "Passwords", sourceBundleID: "com.apple.Passwords",
                     text: "Leaked-Dummy-987!", isSensitive: true, contentKey: "t:p1"),
            ClipItem(kind: .text, sourceAppName: "Keychain Access", sourceBundleID: "com.apple.keychainaccess",
                     text: "Leaked-Dummy-654!", isSensitive: true, contentKey: "t:p2"),
            ClipItem(kind: .text, sourceAppName: "Notes", sourceBundleID: "com.apple.Notes",
                     text: "keep me", contentKey: "t:keep"),
        ]
        struct OldArchive: Encodable { var version = 1; var items: [ClipItem] }
        let historyFile = purgeDir.appendingPathComponent("history.json")
        try? JSONEncoder().encode(OldArchive(items: old)).write(to: historyFile)
        let purged = HistoryStore(settings: settings, baseURL: purgeDir)
        purged.load()
        check(purged.items.map(\.text) == ["keep me"], "Passwords and Keychain items purged on load, others kept")
        let onDisk = (try? String(contentsOf: historyFile, encoding: .utf8)) ?? ""
        check(!onDisk.contains("Leaked-Dummy") && onDisk.contains("keep me"), "purged secrets gone from the history file")
        check(purged.items.allSatisfy { !HistoryLogic.matches($0, query: "Leaked", filter: .all) }, "purged secrets not searchable")
        check(!HistoryLogic.matches(ClipItem(kind: .text, text: "hT7#kq2!Lm", isSensitive: true, contentKey: "s"),
                                    query: "kq2", filter: .all), "masked text not searchable")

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

        // Several items copied together: one file per picture and file, one joined text.
        let together = store.items.filter { $0.kind != .link }
        let files = together.filter { $0.filePath != nil }.count
        let exportsFrom = Date()
        check(watcher.copyToPasteboard(together), "several items copied together")
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        check(files == 2 && urls.count == files && urls.allSatisfy { FileManager.default.fileExists(atPath: $0.path) }, "each picture and file arrives as a file")
        let joined = (pasteboard.pasteboardItems ?? []).filter { !$0.types.contains(.fileURL) }.compactMap { $0.string(forType: .string) }
        check(joined.first?.split(separator: "\n").count == together.count - files, "texts arrive joined by line")
        watcher.poll()
        check(store.items.count == count, "copying several isn't recorded again")
        ClipExport.cleanUp(newerThan: exportsFrom)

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

        // Text recognition on a generated screenshot, then search over the result.
        let ocrImage = NSImage(size: NSSize(width: 900, height: 300), flipped: false) { rect in
            NSColor.white.setFill()
            rect.fill()
            ("Invoice total 4217 dollars" as NSString).draw(at: NSPoint(x: 40, y: 120), withAttributes: [
                .font: NSFont.systemFont(ofSize: 48, weight: .semibold), .foregroundColor: NSColor.black,
            ])
            return true
        }
        let ocrURL = temp.appendingPathComponent("Screenshot OCR test.png")
        try? NSBitmapImageRep(data: ocrImage.tiffRepresentation!)!.representation(using: .png, properties: [:])!.write(to: ocrURL)
        store.add(ClipItem(kind: .screenshot, filePath: ocrURL.path, contentKey: "s:" + ocrURL.path))
        let ocrWorker = OCRWorker(store: store)
        let started = Date()
        if let item = store.items.first { ocrWorker.enqueue(item) }
        while store.items.first?.ocrText == nil, Date().timeIntervalSince(started) < 20 {
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        }
        let recognized = store.items.first?.ocrText ?? "(none)"
        print(String(format: "     OCR took %.2f s: %@", Date().timeIntervalSince(started), recognized))
        check(recognized.localizedCaseInsensitiveContains("invoice"), "text recognised in screenshot")
        check(store.items.filter { HistoryLogic.matches($0, query: "4217", filter: .all) }.count == 1, "search finds screenshot by its text")
        check(store.items.filter { HistoryLogic.matches($0, query: "apple.com", filter: .links) }.count == 1, "search finds link by host")

        // A screenshot copied to the clipboard: macOS marks it with the EXIF comment "Screenshot".
        let shotImage = NSImage(size: NSSize(width: 900, height: 300), flipped: false) { rect in
            NSColor.white.setFill()
            rect.fill()
            ("Boarding pass gate 27" as NSString).draw(at: NSPoint(x: 40, y: 120), withAttributes: [
                .font: NSFont.systemFont(ofSize: 48, weight: .semibold), .foregroundColor: NSColor.black,
            ])
            return true
        }
        let shotCG = shotImage.cgImage(forProposedRect: nil, context: nil, hints: nil)!
        let marked = NSMutableData()
        let destination = CGImageDestinationCreateWithData(marked, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, shotCG, [
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifUserComment: "Screenshot"],
        ] as CFDictionary)
        CGImageDestinationFinalize(destination)
        check(ClipboardWatcher.exifUserComment(of: marked as Data) == "Screenshot", "screenshot marker written and read back")
        put { $0.setData(marked as Data, forType: .png) }
        let clipShot = store.items.first
        check(clipShot?.kind == .screenshot && clipShot?.sourceAppName == "Screenshot", "clipboard screenshot saved as Screenshot")
        check(store.items.filter { HistoryLogic.matches($0, query: "", filter: .screenshots) }.contains { $0.id == clipShot?.id },
              "clipboard screenshot shows under the Screenshots filter")
        if let clipShot { ocrWorker.enqueue(clipShot) }
        let shotStart = Date()
        while store.item(clipShot?.id ?? UUID())?.ocrText == nil, Date().timeIntervalSince(shotStart) < 20 {
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        }
        let shotText = store.item(clipShot?.id ?? UUID())?.ocrText ?? "(none)"
        print("     clipboard screenshot text: \(shotText)")
        check(store.items.filter { HistoryLogic.matches($0, query: "gate 27", filter: .screenshots) }.count == 1,
              "clipboard screenshot found by its text")

        // An ordinary copied picture stays an Image and still gets its text read.
        let plain = NSMutableData()
        let plainDestination = CGImageDestinationCreateWithData(plain, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(plainDestination, shotCG, nil)
        CGImageDestinationFinalize(plainDestination)
        // Different pixels so it isn't treated as a repeat.
        let plainImage = NSImage(size: NSSize(width: 900, height: 300), flipped: false) { rect in
            NSColor.white.setFill()
            rect.fill()
            ("Recipe card lemon tart" as NSString).draw(at: NSPoint(x: 40, y: 120), withAttributes: [
                .font: NSFont.systemFont(ofSize: 48, weight: .semibold), .foregroundColor: NSColor.black,
            ])
            return true
        }
        put { $0.writeObjects([plainImage]) }
        let plainItem = store.items.first
        check(plainItem?.kind == .image, "ordinary copied picture stays an Image")
        if let plainItem { ocrWorker.enqueue(plainItem) }
        let plainStart = Date()
        while store.item(plainItem?.id ?? UUID())?.ocrText == nil, Date().timeIntervalSince(plainStart) < 20 {
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        }
        check(store.items.filter { HistoryLogic.matches($0, query: "lemon", filter: .images) }.count == 1,
              "copied picture found by its text")

        // The panel's event monitors must handle mouse moves and key presses without throwing
        // (reading keyCode from a mouse event raises an exception and used to crash the app).
        do {
            let controller = NotchController(store: store) { _ in AnyView(EmptyView()) }
            let window = NSApp.windows.first?.windowNumber ?? 0
            let move = NSEvent.mouseEvent(with: .mouseMoved, location: NSPoint(x: 10, y: 10), modifierFlags: [], timestamp: 0,
                                          windowNumber: window, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!
            let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window,
                                       context: nil, characters: "a", charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 0)!
            NSApp.postEvent(move, atStart: false)
            NSApp.postEvent(key, atStart: false)
            let until = Date().addingTimeInterval(0.5)
            while let event = NSApp.nextEvent(matching: .any, until: until, inMode: .default, dequeue: true) {
                NSApp.sendEvent(event)
            }
            check(true, "panel event monitors handle mouse and key events")
            controller.close()
        }

        print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
        return failures == 0 ? 0 : 1
    }
}
