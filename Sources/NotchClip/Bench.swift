import AppKit
import NotchClipCore
import QuartzCore
import SwiftUI

/// `NotchClip --bench`: measures how quickly the panel reacts, with 500 sample items in a
/// temporary history (your real history is not touched). Shows the panel at the notch for a
/// few seconds while it runs.
@MainActor
enum Bench {
    static func run() -> Int32 {
        NSApplication.shared.setActivationPolicy(.accessory)
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("NotchClipBench-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: temp) }
        let suite = "NotchClipBench.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        settings.setHistoryLimit(500)
        let store = HistoryStore(settings: settings, baseURL: temp)
        try? FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)

        // 500 items: mostly text and links, every 10th a large screenshot-sized image.
        let now = Date()
        for i in 0..<500 {
            let date = now.addingTimeInterval(TimeInterval(-i * 60))
            if i % 10 == 0 {
                let url = temp.appendingPathComponent("shot-\(i).png")
                writeImage(to: url, seed: i)
                store.add(ClipItem(kind: .screenshot, date: date, sourceAppName: "Screenshot", filePath: url.path, contentKey: "img\(i)"))
            } else if i % 3 == 0 {
                store.add(ClipItem(kind: .link, date: date, sourceAppName: "Safari", text: "https://example.com/page/\(i)", contentKey: "l\(i)"))
            } else {
                store.add(ClipItem(kind: .text, date: date, sourceAppName: "Notes",
                                   text: "Meeting note \(i): bring the printed tickets and meet at the north entrance", contentKey: "t\(i)"))
            }
        }
        // Newest first, so the first card is an image.
        store.add(ClipItem(kind: .screenshot, date: now, sourceAppName: "Screenshot",
                           filePath: temp.appendingPathComponent("shot-0.png").path, contentKey: "img-top"))
        print("items: \(store.items.count)")
        // As the app does at launch and whenever an item arrives.
        ThumbnailCache.shared.prewarm(store.items.filter { $0.kind == .screenshot }.compactMap(\.filePath))

        let actions = PanelActions(copy: { _ in }, togglePin: { _ in }, delete: { _ in }, reveal: { _ in },
                                   clearAll: {}, undoClear: {}, dragProvider: { _ in NSItemProvider() })
        let controller = NotchController { model in AnyView(PanelView(model: model, store: store, actions: actions)) }
        controller.model.store = store
        let frames = FrameRecorder()
        if let view = controller.hostView { frames.attach(to: view) }
        pump(0.6)

        let g = controller.model.geometry
        let away = CGPoint(x: g.centerX, y: g.topY - 400)
        let onNotch = CGPoint(x: g.centerX, y: g.topY - 4)

        var openLatency: [Double] = [], firstFrame: [Double] = [], openDrops: [Int] = [], openFrames: [Int] = []
        var closeLatency: [Double] = [], closeDrops: [Int] = [], uncached: [Int] = []
        var keyLatency: [Double] = [], thumbsReady: [Double] = []
        let trials = 5
        for trial in 0..<trials {
            controller.pointerOverride = away
            controller.simulatePointerMove()
            pump(0.5)

            var openedAt: Double?
            controller.onOpen = { openedAt = CACurrentMediaTime() }
            // A deliberate move up to the notch at about 700 pt/s, one sample every 8 ms (a
            // typical mouse rate), then resting on the notch. Timing starts at the first
            // sample inside the notch area.
            var t0 = 0.0
            var y = g.topY - 160
            while openedAt == nil {
                y = min(onNotch.y, y + 5.6)
                controller.pointerOverride = CGPoint(x: g.centerX, y: y)
                if t0 == 0, y >= g.topY - g.notchHeight - 8 { t0 = CACurrentMediaTime() }
                controller.simulatePointerMove()
                pump(0.008)
                if t0 > 0, CACurrentMediaTime() - t0 > 1 { break }
            }
            guard let opened = openedAt else { print("did not open"); return 1 }
            openLatency.append((opened - t0) * 1000)
            let firstImages = store.items.prefix(6).compactMap(\.filePath)
            uncached.append(firstImages.filter { ThumbnailCache.shared.cached($0) == nil }.count)
            frames.start()
            if firstImages.contains(where: { ThumbnailCache.shared.cached($0) == nil }) {
                while firstImages.contains(where: { ThumbnailCache.shared.cached($0) == nil }), CACurrentMediaTime() - opened < 1 { pump(0.002) }
                thumbsReady.append((CACurrentMediaTime() - opened) * 1000)
            } else {
                thumbsReady.append(0)
            }
            pump(max(0, 0.5 - (CACurrentMediaTime() - opened)))
            let open = frames.stop(since: opened)
            firstFrame.append(open.first * 1000)
            openDrops.append(open.drops)
            openFrames.append(open.count)

            if trial == trials - 1, ProcessInfo.processInfo.environment["BENCH_NO_TYPING"] == nil {
                // Typing into search with 500 items: time from key to the next frame.
                controller.model.searchActive = true
                for ch in "meeting 4" {
                    let k0 = CACurrentMediaTime()
                    controller.model.query.append(ch)
                    frames.start()
                    pump(0.05)
                    let r = frames.stop(since: k0)
                    keyLatency.append(r.first * 1000)
                }
                controller.model.searchActive = false
                controller.model.query = ""
                pump(0.2)
            }

            var closedAt: Double?
            controller.onClose = { closedAt = CACurrentMediaTime() }
            controller.pointerOverride = away
            let c0 = CACurrentMediaTime()
            controller.simulatePointerMove()
            while closedAt == nil, CACurrentMediaTime() - c0 < 2 {
                pump(0.004)
                controller.simulatePointerMove()
            }
            closeLatency.append(((closedAt ?? c0) - c0) * 1000)
            frames.start()
            pump(0.45)
            closeDrops.append(frames.stop(since: closedAt ?? c0).drops)
            ThumbnailCache.shared.panelClosed() // what the app does after the close animation
            controller.onClose = nil
        }
        controller.close()
        pump(0.3)

        // A quick sweep along the menu bar across the notch (about 2500 pt/s) should not open it.
        var passOpened = false
        controller.onOpen = { passOpened = true }
        var x = g.centerX - 300
        while x < g.centerX + 300 {
            controller.pointerOverride = CGPoint(x: x, y: g.topY - 4)
            controller.simulatePointerMove()
            pump(0.008)
            x += 20
        }
        controller.pointerOverride = away
        controller.simulatePointerMove()
        pump(0.2)
        controller.close()

        func median(_ v: [Double]) -> String { v.isEmpty ? "n/a" : String(format: "%.1f ms", v.sorted()[v.count / 2]) }
        func medianInt(_ v: [Int]) -> Int { v.sorted()[v.count / 2] }
        print("display refresh: \(String(format: "%.0f", frames.refreshRate)) Hz")
        print("hover to open (median of \(trials)): \(median(openLatency))")
        print("open to first frame: \(median(firstFrame)) (all: \(firstFrame.map { Int($0) }))")
        print("frames in 0.5 s of opening: \(medianInt(openFrames)), dropped: \(medianInt(openDrops)) (all trials: \(openDrops))")
        print("thumbnails not ready at open (of first 6 cards): \(uncached)")
        print("open to thumbnails shown: \(median(thumbsReady)) (all: \(thumbsReady.map { Int($0) }))")
        print("pointer leaves to close: \(median(closeLatency))")
        print("quick sweep past the notch opened it: \(passOpened ? "yes" : "no")")
        print("dropped frames while closing: \(closeDrops)")
        print("search keystroke to frame (500 items): median \(median(keyLatency)), max \(String(format: "%.1f ms", keyLatency.max() ?? 0)) (all: \(keyLatency.map { Int($0) }))")
        return 0
    }

    static func pump(_ seconds: TimeInterval) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end { RunLoop.main.run(mode: .default, before: min(end, Date().addingTimeInterval(0.002))) }
    }

    private static func writeImage(to url: URL, seed: Int) {
        let size = NSSize(width: 3024, height: 1964) // a full Retina screenshot
        let image = NSImage(size: size, flipped: false) { rect in
            NSColor(hue: CGFloat(seed % 37) / 37, saturation: 0.5, brightness: 0.8, alpha: 1).setFill()
            rect.fill()
            NSColor.white.setFill()
            for row in 0..<40 { NSRect(x: 80, y: CGFloat(row) * 48 + 20, width: CGFloat(800 + (row * seed) % 1800), height: 22).fill() }
            return true
        }
        guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
              let data = rep.representation(using: .png, properties: [:]) else { return }
        try? data.write(to: url)
    }
}

/// Counts display frames with a display link on the panel's view; a frame that arrives
/// later than 1.5 frame intervals counts as dropped.
@MainActor
final class FrameRecorder: NSObject {
    private var link: CADisplayLink?
    private var stamps: [Double] = []
    private var recording = false
    private(set) var refreshRate: Double = 60

    func attach(to view: NSView) {
        let link = view.displayLink(target: self, selector: #selector(tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func tick(_ link: CADisplayLink) {
        if link.duration > 0 { refreshRate = 1 / link.duration }
        if recording { stamps.append(CACurrentMediaTime()) }
    }

    func start() {
        stamps = []
        recording = true
    }

    func stop(since start: Double) -> (first: Double, count: Int, drops: Int) {
        recording = false
        let interval = 1 / refreshRate
        var drops = 0
        for (a, b) in zip(stamps, stamps.dropFirst()) where b - a > interval * 1.5 {
            drops += Int(((b - a) / interval).rounded()) - 1
        }
        let first = stamps.first.map { $0 - start } ?? -1
        return (first, stamps.count, drops)
    }
}
