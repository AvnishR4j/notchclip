import AppKit
import NotchClipCore
import SwiftUI

/// `NotchClip --render-preview <folder>`: draws the closed and open island with sample
/// items into PNG files, to check the look without touching real history.
@MainActor
enum PreviewRenderer {
    static func run(outputFolder: String) -> Int32 {
        let out = URL(fileURLWithPath: outputFolder, isDirectory: true)
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("NotchClipPreview-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: temp) }
        let suite = "NotchClipPreview.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = HistoryStore(settings: AppSettings(defaults: defaults), baseURL: temp)
        let photo = temp.appendingPathComponent("photo.png")
        let shot = temp.appendingPathComponent("Screenshot 2026-12-18 at 9.41.00 PM.png")
        writeSampleImage(to: photo, text: nil)
        writeSampleImage(to: shot, text: "Invoice total $42.00")

        let now = Date()
        let samples: [ClipItem] = [
            ClipItem(kind: .text, date: now.addingTimeInterval(-50000), sourceAppName: "Notes", sourceBundleID: "com.apple.Notes",
                     text: "Wi-Fi: StudioGuest", pinned: true, contentKey: "p1"),
            ClipItem(kind: .link, date: now.addingTimeInterval(-60000), sourceAppName: "Safari", sourceBundleID: "com.apple.Safari",
                     text: "https://developer.apple.com/documentation/appkit", pinned: true, contentKey: "p2"),
            ClipItem(kind: .file, date: now.addingTimeInterval(-900), sourceAppName: "Finder", sourceBundleID: "com.apple.finder",
                     filePath: "/System/Applications/Calculator.app", contentKey: "f1"),
            ClipItem(kind: .image, date: now.addingTimeInterval(-1500), sourceAppName: "Preview", sourceBundleID: "com.apple.Preview",
                     filePath: photo.path, contentKey: "i1"),
            ClipItem(kind: .text, date: now.addingTimeInterval(-2400), sourceAppName: "Notes", sourceBundleID: "com.apple.Notes",
                     text: "hT7#kq2!Lm", isSensitive: true, contentKey: "s1"),
            ClipItem(kind: .link, date: now.addingTimeInterval(-300), sourceAppName: "Safari", sourceBundleID: "com.apple.Safari",
                     text: "https://www.apple.com/macbook-pro/", contentKey: "l1"),
            ClipItem(kind: .screenshot, date: now.addingTimeInterval(-120), sourceAppName: "Screenshot", sourceBundleID: "com.apple.screenshot.launcher",
                     filePath: shot.path, contentKey: "sc1"),
            ClipItem(kind: .text, date: now.addingTimeInterval(-10), sourceAppName: "Terminal", sourceBundleID: "com.apple.Terminal",
                     text: "Meet at 6:30 by the north entrance. Bring the printed tickets and the charger for the projector.", contentKey: "t1"),
        ]
        for item in samples { store.add(item) }

        // Thumbnails load asynchronously in the app; warm them so the render shows them.
        var ready = false
        Task {
            for path in [photo.path, shot.path] { _ = await ThumbnailCache.shared.thumbnail(for: path) }
            ready = true
        }
        while !ready { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }

        let model = NotchModel()
        model.geometry = NotchGeometry.current() ?? .placeholder
        model.store = store
        let size = CGSize(width: model.openWidth + 28 + NotchModel.margin * 2, height: model.maxOpenHeight + NotchModel.margin)

        // Draws through a real off-screen window: ImageRenderer can't draw scroll views
        // and dims images, so it doesn't show what the app really looks like.
        let actions = PanelActions(
            copy: { _ in }, togglePin: { _ in }, delete: { _ in }, reveal: { _ in },
            clearAll: {}, undoClear: {}, dragProvider: { _ in NSItemProvider() })
        let root = NotchRootView(model: model) { PanelView(model: model, store: store, actions: actions) }
        let host = NSHostingView(rootView: root)
        host.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: NSRect(x: -6000, y: -6000, width: size.width, height: size.height),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.backgroundColor = NSColor(white: 0.55, alpha: 1)
        window.contentView = host
        window.orderFrontRegardless()

        func render(_ name: String) {
            RunLoop.main.run(until: Date().addingTimeInterval(0.8))
            host.layoutSubtreeIfNeeded()
            guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
            host.cacheDisplay(in: host.bounds, to: rep)
            let url = out.appendingPathComponent(name)
            try? rep.representation(using: .png, properties: [:])?.write(to: url)
            print("wrote \(url.path)")
        }

        render("closed.png")
        model.isOpen = true; model.cardsShown = true
        render("open.png")
        model.selectedID = store.items.first { !$0.pinned }?.id
        model.pendingUndoCount = 6
        render("selected-undo.png")
        model.selectedID = nil
        model.pendingUndoCount = nil
        model.searchActive = true
        model.query = "apple"
        render("search.png")
        model.searchActive = false
        model.query = ""
        model.filterRowOpen = true
        model.filter = .links
        render("filters.png")
        model.filterRowOpen = false
        model.filter = .all
        for item in store.items where item.pinned { store.togglePin(item.id) }
        render("open-no-pins.png")
        model.filter = .screenshots
        model.query = "nothing-matches"
        render("no-match.png")
        model.filter = .all
        model.query = ""
        let removed = store.clearUnpinned()
        store.purgeFiles(of: removed)
        render("empty.png")
        window.orderOut(nil)
        return 0
    }

    private static func writeSampleImage(to url: URL, text: String?) {
        let image = NSImage(size: NSSize(width: 640, height: 400), flipped: false) { rect in
            if let text {
                NSColor.white.setFill()
                rect.fill()
                let attributes: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: 44, weight: .semibold),
                    .foregroundColor: NSColor.black,
                ]
                (text as NSString).draw(at: NSPoint(x: 40, y: 170), withAttributes: attributes)
            } else {
                NSGradient(colors: [.systemPurple, .systemOrange])?.draw(in: rect, angle: 35)
            }
            return true
        }
        if let tiff = image.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
            try? png.write(to: url)
        }
    }
}
