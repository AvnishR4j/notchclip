import AppKit
import NotchClipCore
import QuartzCore
import SwiftUI

/// `NotchClip --check-close [folder]`: opens and closes the real panel and, on every display
/// refresh, measures what it would leave visible on a white menu bar outside the physical notch.
/// With a folder, also saves the frames of one close. Uses sample items only.
///
/// `NotchClip --check-close onscreen` only plays hovers over a light window, to record the real
/// screen with another tool.
@MainActor
enum CloseCheck {
    private struct Sample {
        let time: Double
        /// Darkened pixels (2x) outside the notch, and how far they reach beside and below it, in points.
        let pixels: Int, beside: Double, below: Double, darkest: Double
        /// Drawn anywhere, the notch included.
        let drawn: Int
        let width: Double
    }

    static func run(folder: String?) -> Int32 {
        NSApplication.shared.setActivationPolicy(.accessory)
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("NotchClipClose-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }
        let suite = "NotchClipClose.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        settings.setHistoryLimit(100)
        let store = HistoryStore(settings: settings, baseURL: temp)
        for i in 0..<8 { store.add(ClipItem(kind: .text, text: "Sample note \(i)", contentKey: "c\(i)")) }
        if let first = store.items.first { store.togglePin(first.id) }
        print("sample items: \(store.items.count)")
        let controller = NotchController { model in AnyView(PanelView(model: model, store: store, actions: .none)) }
        controller.model.store = store
        controller.model.filterRowOpen = true // the tallest everyday panel
        guard controller.model.geometry.hasNotch, let host = controller.hostView else { print("no notch on this Mac"); return 1 }
        let g = controller.model.geometry
        let away = CGPoint(x: g.centerX, y: g.topY - 500)
        controller.pointerOverride = away

        if folder == "onscreen" {
            playOnScreen(controller, g: g, away: away)
            return 0
        }

        var samples: [Sample] = [], saved: [(Double, NSBitmapImageRep)] = []
        var start = 0.0, recording = false, saving = false
        let ticker = Ticker {
            guard recording else { return }
            let time = (CACurrentMediaTime() - start) * 1000
            guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
            host.cacheDisplay(in: host.bounds, to: rep)
            samples.append(measure(rep, host: host, g: g, time: time))
            if saving { saved.append((time, rep)) }
        }
        ticker.attach(to: host)
        Bench.pump(0.5)

        func report(_ name: String) -> Bool {
            samples.sort { $0.time < $1.time }
            let last = samples.last { $0.pixels > 0 }
            print("\(name): \(samples.count) frames, last one with anything outside the notch at \(last.map { String(format: "%.0f ms", $0.time) } ?? "none")")
            for s in samples where s.pixels > 0 && s.beside < 40 {
                print(String(format: "  %4.0f ms  %5d px outside, %4.1f pt beside, %4.1f pt below, %3.0f%% black", s.time, s.pixels, s.beside, s.below, s.darkest * 100))
            }
            if let tucked = samples.filter({ $0.time > 300 && $0.drawn > 0 && $0.pixels == 0 }).map(\.width).min() {
                print(String(format: "  behind the notch it settles at %.1f pt wide; the notch is %.1f pt", tucked, g.notchWidth))
            }
            // Black beside the notch once the island is no taller than the menu bar: what the eye catches.
            let slivers = samples.filter { $0.beside > 0 && $0.below < 4 && $0.pixels > 0 }
            print("  frames ending as slivers beside the notch: \(slivers.count)")
            let rest = samples.suffix(10)
            let clean = rest.allSatisfy { $0.pixels == 0 }
            print("  resting: \(rest.map(\.pixels).max() ?? 0) px outside the notch, \(rest.map(\.drawn).max() ?? 0) px drawn at all")
            return clean && slivers.isEmpty
        }

        for _ in 0..<6 { // several closes, so refreshes fall at different moments of the animation
            controller.open()
            Bench.pump(0.5)
            saving = folder != nil && saved.isEmpty
            controller.close()
            start = CACurrentMediaTime(); recording = true
            Bench.pump(0.6)
            recording = false; saving = false
        }
        let closeClean = report("close")
        if let folder {
            try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            for (time, rep) in saved {
                // The frame's own pixels, over white.
                guard let frame = rep.cgImage, let context = CGContext(
                    data: nil, width: frame.width, height: frame.height, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { continue }
                let rect = CGRect(x: 0, y: 0, width: frame.width, height: frame.height)
                context.setFillColor(.white)
                context.fill(rect)
                context.draw(frame, in: rect)
                if let image = context.makeImage(), let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) {
                    try? png.write(to: URL(fileURLWithPath: folder).appendingPathComponent(String(format: "close-%04.0fms.png", time)))
                }
            }
        }
        print(closeClean ? "PASSED" : "FAILED")
        return closeClean ? 0 : 1
    }

    /// Hover on and off in different ways above a light window and a light menu bar, two quiet seconds at the end.
    private static func playOnScreen(_ controller: NotchController, g: NotchGeometry, away: CGPoint) {
        let window = NSWindow(contentRect: NSRect(x: g.centerX - 450, y: g.topY - 33 - 500, width: 900, height: 472),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = "Light window"
        window.appearance = NSAppearance(named: .aqua)
        window.backgroundColor = .white
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.level = .floating
        window.orderFrontRegardless()
        let menuBar = NSPanel(contentRect: NSRect(x: g.centerX - 450, y: g.topY - 33, width: 900, height: 33),
                              styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        menuBar.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 2)
        menuBar.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        menuBar.backgroundColor = NSColor(white: 0.96, alpha: 1)
        menuBar.orderFrontRegardless()
        Bench.pump(1)

        func move(to point: CGPoint) {
            controller.pointerOverride = point
            controller.simulatePointerMove()
        }
        let onNotch = CGPoint(x: g.centerX, y: g.topY - 6)
        for stay in [0.8, 0.8, 0.3, 0.3, 0.12, 0.08, 0.05] { // slow hovers down to barely touching the notch
            move(to: onNotch)
            Bench.pump(stay)
            move(to: away)
            Bench.pump(1)
        }
        // Leaving slowly downwards, then sideways along the menu bar.
        for step in [CGVector(dx: 0, dy: -4), CGVector(dx: 6, dy: 0)] {
            move(to: onNotch)
            Bench.pump(0.5)
            var point = onNotch
            for _ in 0..<80 {
                point.x += step.dx
                point.y += step.dy
                move(to: point)
                Bench.pump(0.008)
            }
            Bench.pump(1)
        }
        // Back onto the notch while it is still closing.
        move(to: onNotch); Bench.pump(0.5)
        controller.close(); Bench.pump(0.08)
        controller.open(); Bench.pump(0.5)
        move(to: away)
        Bench.pump(2.5)
    }

    private static func measure(_ rep: NSBitmapImageRep, host: NSView, g: NotchGeometry, time: Double) -> Sample {
        let scale = Double(rep.pixelsWide) / host.bounds.width
        let left = (host.bounds.width - g.notchWidth) / 2, right = left + g.notchWidth, bottom = Double(g.notchHeight)
        let radius = 10.0 // the real notch's lower corners, about
        guard let data = rep.bitmapData else { return Sample(time: time, pixels: -1, beside: 0, below: 0, darkest: 0, drawn: 0, width: 0) }
        let alphaAt = rep.bitmapFormat.contains(.alphaFirst) ? 0 : rep.samplesPerPixel - 1
        var pixels = 0, beside = 0.0, below = 0.0, darkest = 0.0, drawn = 0, minX = Double.infinity, maxX = 0.0
        for py in 0..<rep.pixelsHigh {
            let y = (Double(py) + 0.5) / scale
            for px in 0..<rep.pixelsWide {
                let a = data[py * rep.bytesPerRow + px * rep.samplesPerPixel + alphaAt]
                guard a > 2 else { continue }
                drawn += 1
                let x = (Double(px) + 0.5) / scale
                minX = min(minX, x); maxX = max(maxX, x)
                if x > left, x < right, y < bottom {
                    // Inside the notch's box: hidden, unless past a rounded corner.
                    let cx = x < left + radius ? left + radius : (x > right - radius ? right - radius : x)
                    let cy = min(y, bottom - radius)
                    if hypot(x - cx, y - cy) <= radius + 0.25 { continue }
                }
                pixels += 1
                beside = max(beside, left - x, x - right)
                below = max(below, y - bottom)
                darkest = max(darkest, Double(a) / 255)
            }
        }
        return Sample(time: time, pixels: pixels, beside: beside, below: below, darkest: darkest, drawn: drawn, width: maxX > minX ? maxX - minX : 0)
    }

    @MainActor
    private final class Ticker: NSObject {
        private let action: () -> Void
        private var link: CADisplayLink?
        init(_ action: @escaping () -> Void) { self.action = action }
        func attach(to view: NSView) {
            let link = view.displayLink(target: self, selector: #selector(tick))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
            link.add(to: .main, forMode: .common)
            self.link = link
        }
        @objc private func tick() { action() }
    }
}
