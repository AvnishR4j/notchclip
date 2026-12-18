import AppKit
import NotchClipCore
import SwiftUI

/// `NotchClip --render-media <folder>`: draws launch images and the frames of a demo video
/// from the app's real panel views, with made-up sample items (never your history).
/// Every frame is set explicitly (animations follow the app's spring curves computed by
/// hand), so the output is the same each run.
@MainActor
enum MediaRenderer {
    static func run(outputFolder: String) -> Int32 {
        NSApplication.shared.setActivationPolicy(.accessory)
        let out = URL(fileURLWithPath: outputFolder, isDirectory: true)
        let framesDir = out.appendingPathComponent("frames", isDirectory: true)
        try? FileManager.default.removeItem(at: framesDir)
        try? FileManager.default.createDirectory(at: framesDir, withIntermediateDirectories: true)
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("NotchClipMedia-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }
        let suite = "NotchClipMedia.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        // Sample history (made up).
        let store = HistoryStore(settings: AppSettings(defaults: defaults), baseURL: temp)
        let editor = temp.appendingPathComponent("Screenshot editor.png")
        let landing = temp.appendingPathComponent("landing.png")
        SampleArt.writeEditor(to: editor)
        SampleArt.writeLanding(to: landing)
        let now = Date()
        func at(_ minutes: Double) -> Date { now.addingTimeInterval(-minutes * 60) }
        let samples: [ClipItem] = [
            ClipItem(kind: .text, date: at(3000), sourceAppName: "Notes", text: "Wi-Fi: Studio-5G", pinned: true, contentKey: "pin1"),
            ClipItem(kind: .link, date: at(3100), sourceAppName: "Safari", text: "https://github.com/", pinned: true, contentKey: "pin2"),
            ClipItem(kind: .text, date: at(95), sourceAppName: "Notes", text: "Design review at 4 pm, room 2", contentKey: "t2"),
            ClipItem(kind: .text, date: at(60), sourceAppName: "Notes", text: "hunter2-Example!", isSensitive: true, contentKey: "s1"),
            ClipItem(kind: .image, date: at(40), sourceAppName: "Preview", filePath: landing.path, contentKey: "i1"),
            ClipItem(kind: .link, date: at(25), sourceAppName: "Safari", text: "https://developer.apple.com/swiftui/", contentKey: "l1"),
            ClipItem(kind: .screenshot, date: at(8), sourceAppName: "Screenshot", filePath: editor.path,
                     ocrText: "Release notes v1.0", contentKey: "sc1"),
            ClipItem(kind: .text, date: at(1), sourceAppName: "Notes", text: "Meeting notes: ship v1.0 Friday", contentKey: "t1"),
        ]
        for item in samples { store.add(item) }
        var ready = false
        Task {
            for path in [editor.path, landing.path] { _ = await ThumbnailCache.shared.thumbnail(for: path) }
            ready = true
        }
        while !ready { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }

        let model = NotchModel()
        model.geometry = .placeholder
        model.store = store
        model.cardsShown = true
        let actions = PanelActions(copy: { _ in }, togglePin: { _ in }, delete: { _ in }, reveal: { _ in },
                                   clearAll: {}, undoClear: {}, dragProvider: { _ in NSItemProvider() })
        let meeting = store.items.first { $0.contentKey == "t1" }!.id

        let state = SceneState()
        func scene(_ canvas: CGSize, zoom: CGFloat, closeup: Bool = false) -> some View {
            MediaScene(model: model, store: store, actions: actions, state: state, canvas: canvas, zoom: zoom, closeup: closeup)
        }

        // Stills.
        state.openness = 1; state.content = 1; state.cursor = nil
        model.isOpen = true
        func still(_ name: String, _ canvas: CGSize, zoom: CGFloat, closeup: Bool = false, pixelScale: CGFloat) {
            let frame = Frame(view: scene(canvas, zoom: zoom, closeup: closeup), size: canvas)
            frame.write(to: out.appendingPathComponent(name), pixelScale: pixelScale)
            print("wrote \(name)")
        }
        state.hoverID = nil
        still("x-hero.png", CGSize(width: 1600, height: 900), zoom: 1.9, pixelScale: 1)
        still("linkedin-hero.png", CGSize(width: 1200, height: 1200), zoom: 1.68, pixelScale: 1)
        let closeSize = CGSize(width: model.openWidth + 24 + 120, height: model.openHeight + 90)
        still("panel-closeup.png", closeSize, zoom: 1, closeup: true, pixelScale: 2)

        // Video frames, 60 fps.
        let canvas = CGSize(width: 1600, height: 900)
        let zoom: CGFloat = 1.9
        let fps = 60.0
        let duration = 9.6
        let frame = Frame(view: scene(canvas, zoom: zoom), size: canvas)
        let openSpring = Spring(response: 0.28, damping: 0.86)
        let closeSpring = Spring(response: 0.22, damping: 0.9)
        let height = SpringValue(model.openHeight)
        let query = "notes"
        // Timeline (seconds).
        let tOpen = 1.05, tType = 2.7, tKey = 0.17, tHover = 4.6, tClick = 5.9, tClose = 6.55

        // Screen positions (canvas points) for the pointer.
        let topY = MediaScene.screenTop(canvas)
        let notchPoint = CGPoint(x: canvas.width / 2 + 6, y: topY + 14)
        let start = CGPoint(x: canvas.width / 2 - 330, y: canvas.height * 0.66)
        let cardPoint = MediaScene.firstCardCenter(model: model, canvas: canvas, zoom: zoom, searching: true)
        let rest = CGPoint(x: canvas.width / 2 + 260, y: canvas.height * 0.72)

        let count = Int(duration * fps)
        for index in 0..<count {
            let t = Double(index) / fps
            var quiet = Transaction()
            quiet.disablesAnimations = true
            withTransaction(quiet) {
                // Island open/close.
                if t < tOpen {
                    state.openness = 0
                } else if t < tClose {
                    state.openness = openSpring.value(t - tOpen)
                } else {
                    state.openness = 1 - closeSpring.value(t - tClose)
                }
                model.isOpen = t >= tOpen && t < tClose + 0.05
                state.content = t < tOpen ? 0 : (t < tClose ? ease(min(1, (t - tOpen) / 0.16)) : max(0, 1 - (t - tClose) / 0.1))
                // Search typing.
                let typed = t < tType ? 0 : min(query.count, Int((t - tType) / tKey) + 1)
                let searching = t >= tType && t < tClose
                if model.searchActive != searching { model.searchActive = searching }
                let q = searching ? String(query.prefix(typed)) : ""
                if model.query != q { model.query = q }
                height.retarget(model.openHeight, at: t)
                state.height = height.value(at: t, spring: openSpring)
                // Hover and click.
                state.hoverID = (t >= tHover && t < tClose) ? meeting : nil
                model.copiedID = (t >= tClick && t < tClose + 0.2) ? meeting : nil
                state.pressed = t >= tClick && t < tClick + 0.1
                // Pointer path.
                if t < 0.25 {
                    state.cursor = start
                } else if t < tOpen {
                    state.cursor = mix(start, notchPoint, ease((t - 0.25) / (tOpen - 0.25)))
                } else if t < tType {
                    state.cursor = notchPoint
                } else if t < tHover {
                    state.cursor = mix(notchPoint, cardPoint, ease(min(1, (t - 3.9) / 0.7)))
                } else if t < tClose + 0.15 {
                    state.cursor = cardPoint
                } else {
                    state.cursor = mix(cardPoint, rest, ease(min(1, (t - tClose - 0.15) / 0.8)))
                }
            }
            frame.write(to: framesDir.appendingPathComponent(String(format: "frame-%05d.png", index)), pixelScale: 1)
            if index % 60 == 0 { print("frame \(index)/\(count)") }
        }
        print("wrote \(count) frames to \(framesDir.path)")
        return 0
    }

    static func ease(_ x: Double) -> Double {
        let c = min(max(x, 0), 1)
        return c < 0.5 ? 4 * c * c * c : 1 - pow(-2 * c + 2, 3) / 2
    }

    static func mix(_ a: CGPoint, _ b: CGPoint, _ p: Double) -> CGPoint {
        CGPoint(x: a.x + (b.x - a.x) * p, y: a.y + (b.y - a.y) * p)
    }
}

/// SwiftUI's spring(response:dampingFraction:) as a function of time, from 0 to 1.
struct Spring {
    let response: Double
    let damping: Double

    func value(_ t: Double) -> Double {
        guard t > 0 else { return 0 }
        let w0 = 2 * Double.pi / response
        let wd = w0 * (1 - damping * damping).squareRoot()
        let decay = exp(-damping * w0 * t)
        return 1 - decay * (cos(wd * t) + damping * w0 / wd * sin(wd * t))
    }
}

/// A value that springs to each new target from wherever it was.
@MainActor
final class SpringValue {
    private var from: Double
    private var to: Double
    private var since = 0.0
    private var last = 0.0

    init(_ value: Double) {
        from = value
        to = value
    }

    func retarget(_ target: Double, at t: Double) {
        guard target != to else { return }
        from = last
        to = target
        since = t
    }

    func value(at t: Double, spring: Spring) -> Double {
        last = from + (to - from) * spring.value(t - since)
        return last
    }
}

@MainActor
@Observable
final class SceneState {
    var openness: Double = 0
    var content: Double = 0
    var height: Double = 0
    var cursor: CGPoint?
    var hoverID: UUID?
    var pressed = false
}

/// Renders a view through a real off-screen window, at 2x, scaled down to the requested pixel size.
@MainActor
final class Frame {
    private let host: NSView
    private let window: NSWindow
    private let size: CGSize

    init(view: some View, size: CGSize) {
        self.size = size
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
        host.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: NSRect(x: -9000, y: -9000, width: size.width, height: size.height),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        window.orderFrontRegardless()
        self.host = host
        self.window = window
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
    }

    /// `pixelScale` 1 writes size.width × size.height pixels (drawn at 2x and reduced, for crisp edges).
    func write(to url: URL, pixelScale: CGFloat) {
        RunLoop.main.run(until: Date().addingTimeInterval(0.004))
        host.layoutSubtreeIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        guard let source = rep.cgImage else { return }
        let width = Int(size.width * pixelScale), height = Int(size.height * pixelScale)
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return }
        ctx.interpolationQuality = .high
        ctx.draw(source, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let image = ctx.makeImage() else { return }
        let out = NSBitmapImageRep(cgImage: image)
        try? out.representation(using: .png, properties: [:])?.write(to: url)
    }
}

/// The top of a MacBook screen with the notch, the island opening from it, and a small wordmark.
struct MediaScene: View {
    let model: NotchModel
    let store: HistoryStore
    let actions: PanelActions
    let state: SceneState
    let canvas: CGSize
    let zoom: CGFloat
    var closeup = false

    static func screenTop(_ canvas: CGSize) -> CGFloat { canvas.height >= canvas.width ? 300 : 74 }
    static let bezel: CGFloat = 16

    /// Where the newest card sits on the canvas (for the pointer), with search showing.
    static func firstCardCenter(model: NotchModel, canvas: CGSize, zoom: CGFloat, searching: Bool) -> CGPoint {
        let top = screenTop(canvas) + bezel
        // Notch strip, then search line and pinned row (if any match) before the cards.
        var y = model.geometry.notchHeight + NotchModel.topPadding
        if searching { y += NotchModel.searchLineHeight + NotchModel.rowSpacing }
        // The pinned row (its item comes from Notes, so it matches the search too).
        y += NotchModel.pinnedRowHeight + NotchModel.rowSpacing
        // Lower half of the card, clear of the buttons that appear at its top.
        y += NotchModel.cardSize.height * 0.68
        let x = -model.openWidth / 2 + NotchModel.sidePadding + 3 + NotchModel.cardSize.width / 2
        return CGPoint(x: canvas.width / 2 + x * zoom, y: top + y * zoom)
    }

    var body: some View {
        if closeup {
            ZStack(alignment: .top) {
                LinearGradient(colors: [Color(white: 0.17), Color(white: 0.09)], startPoint: .top, endPoint: .bottom)
                island
            }
        } else {
            ZStack(alignment: .topLeading) {
                backdrop
                screen
                wordmark
                if let cursor = state.cursor {
                    Pointer(pressed: state.pressed)
                        .frame(width: 22, height: 32)
                        .position(x: cursor.x + 8, y: cursor.y + 13)
                }
            }
            .environment(\.forcedHoverID, state.hoverID)
        }
    }

    private var backdrop: some View {
        ZStack {
            Color(red: 0.02, green: 0.02, blue: 0.03)
            RadialGradient(colors: [Color(red: 0.16, green: 0.18, blue: 0.30).opacity(0.55), .clear],
                           center: UnitPoint(x: 0.5, y: 0.0), startRadius: 0, endRadius: canvas.width * 0.6)
        }
        .frame(width: canvas.width, height: canvas.height)
    }

    /// A MacBook display from the top: thin black bezel, wallpaper, menu bar, and the island.
    private var screen: some View {
        let top = Self.screenTop(canvas)
        let inset: CGFloat = canvas.width > 1300 ? 120 : 70
        let width = canvas.width - inset * 2
        return ZStack(alignment: .top) {
            // Lid and bezel.
            RoundedRectangle(cornerRadius: 34, style: .continuous)
                .fill(LinearGradient(colors: [Color(white: 0.16), Color(white: 0.07)], startPoint: .top, endPoint: .bottom))
            RoundedRectangle(cornerRadius: 33, style: .continuous)
                .fill(Color(white: 0.015))
                .padding(1.2)
            // Display.
            ZStack(alignment: .top) {
                Wallpaper()
                MenuBar(zoom: zoom)
                island
                    .environment(\.forcedHoverID, state.hoverID)
                    .scaleEffect(zoom, anchor: .top)
            }
            .clipShape(UnevenRoundedRectangle(topLeadingRadius: 20, topTrailingRadius: 20, style: .continuous))
            .padding(.horizontal, Self.bezel)
            .padding(.top, Self.bezel)
        }
        .frame(width: width, height: canvas.height - top + 60)
        .shadow(color: .black.opacity(0.6), radius: 40, y: 20)
        .offset(x: inset, y: top)
    }

    /// The real panel inside the island, with the island's size following the scene state.
    private var island: some View {
        let p = CGFloat(state.openness)
        let ear: CGFloat = 6 + 6 * min(max(p, 0), 1)
        let bottom: CGFloat = 10 + 12 * min(max(p, 0), 1)
        let openH = closeup ? model.openHeight : CGFloat(state.height == 0 ? model.openHeight : state.height)
        let width = model.closedWidth + (model.openWidth - model.closedWidth) * p + ear * 2
        let height = max(model.closedHeight, model.closedHeight + (openH - model.closedHeight) * p)
        let shape = IslandShape(ear: ear, bottomRadius: bottom)
        return ZStack(alignment: .top) {
            shape.fill(Color.black)
            PanelView(model: model, store: store, actions: actions, staticLayout: true)
                .padding(.horizontal, 12)
                .frame(width: model.openWidth + 24, height: model.maxOpenHeight, alignment: .top)
                .opacity(closeup ? 1 : state.content)
                .scaleEffect(0.96 + 0.04 * min(max(p, 0), 1), anchor: .top)
                .allowsHitTesting(false)
        }
        .frame(width: width, height: height, alignment: .top)
        .clipShape(shape)
        .background(shape.fill(Color.black).shadow(color: .black.opacity(0.45 * min(max(p, 0), 1)), radius: 20, y: 8))
        .preferredColorScheme(.dark)
    }

    private var wordmark: some View {
        HStack(spacing: 10) {
            if let icon = NSImage(named: "AppIcon") ?? Bundle.main.image(forResource: "AppIcon") ?? MediaScene.iconFromProject() {
                Image(nsImage: icon).resizable().interpolation(.high).frame(width: 34, height: 34)
            }
            Text("NotchClip")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white.opacity(0.88))
        }
        .padding(26)
        .frame(width: canvas.width, height: canvas.height, alignment: .bottomLeading)
    }

    /// When run from the build folder the icon isn't in a bundle; read it from the project.
    static func iconFromProject() -> NSImage? {
        let path = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
            .appendingPathComponent("../../../Resources/AppIcon.icns").standardized.path
        return NSImage(contentsOfFile: path) ?? NSImage(contentsOfFile: FileManager.default.currentDirectoryPath + "/Resources/AppIcon.icns")
    }
}

/// A calm dark wallpaper: soft colour fields made of gradients (no blur, which off-screen drawing skips).
private struct Wallpaper: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.07, green: 0.08, blue: 0.14), Color(red: 0.03, green: 0.03, blue: 0.06)],
                           startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [Color(red: 0.30, green: 0.22, blue: 0.55).opacity(0.55), .clear],
                           center: UnitPoint(x: 0.18, y: 0.85), startRadius: 0, endRadius: 620)
            RadialGradient(colors: [Color(red: 0.10, green: 0.35, blue: 0.55).opacity(0.45), .clear],
                           center: UnitPoint(x: 0.85, y: 0.7), startRadius: 0, endRadius: 560)
        }
    }
}

/// A plain menu bar: faint placeholder shapes for menus and status items, no real text.
private struct MenuBar: View {
    let zoom: CGFloat

    var body: some View {
        let h = 32 * zoom
        HStack(spacing: 14 * zoom) {
            Circle().fill(.white.opacity(0.55)).frame(width: 9 * zoom, height: 9 * zoom)
            ForEach([34, 30, 26, 38], id: \.self) { w in
                Capsule().fill(.white.opacity(0.22)).frame(width: CGFloat(w) * zoom, height: 5 * zoom)
            }
            Spacer()
            ForEach([12, 12, 16, 44], id: \.self) { w in
                Capsule().fill(.white.opacity(0.22)).frame(width: CGFloat(w) * zoom, height: 5 * zoom)
            }
        }
        .padding(.horizontal, 16 * zoom)
        .frame(height: h)
        .background(Color.white.opacity(0.035))
    }
}

/// An arrow pointer drawn from scratch.
private struct Pointer: View {
    let pressed: Bool

    var body: some View {
        PointerShape()
            .fill(Color.black)
            .overlay(PointerShape().stroke(Color.white, style: StrokeStyle(lineWidth: 1.6, lineJoin: .round)))
            .shadow(color: .black.opacity(0.5), radius: 2, y: 1)
            .scaleEffect(pressed ? 0.88 : 1, anchor: .topLeading)
    }
}

private struct PointerShape: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        let w = r.width, h = r.height
        p.move(to: CGPoint(x: 0, y: 0))
        p.addLine(to: CGPoint(x: 0, y: h * 0.78))
        p.addLine(to: CGPoint(x: w * 0.27, y: h * 0.58))
        p.addLine(to: CGPoint(x: w * 0.45, y: h * 0.98))
        p.addLine(to: CGPoint(x: w * 0.62, y: h * 0.91))
        p.addLine(to: CGPoint(x: w * 0.45, y: h * 0.53))
        p.addLine(to: CGPoint(x: w * 0.82, y: h * 0.53))
        p.closeSubpath()
        return p
    }
}

/// Made-up pictures for the sample items.
enum SampleArt {
    /// A dark code editor with coloured lines (shapes, no real text) and the words "Release notes".
    static func writeEditor(to url: URL) {
        write(to: url, size: NSSize(width: 1600, height: 1000)) { rect in
            NSColor(red: 0.11, green: 0.12, blue: 0.15, alpha: 1).setFill(); rect.fill()
            NSColor(red: 0.08, green: 0.085, blue: 0.11, alpha: 1).setFill()
            NSRect(x: 0, y: 0, width: 300, height: rect.height).fill()
            NSColor(red: 0.16, green: 0.17, blue: 0.21, alpha: 1).setFill()
            NSRect(x: 0, y: rect.height - 56, width: rect.width, height: 56).fill()
            for (i, c) in [NSColor.systemRed, .systemYellow, .systemGreen].enumerated() {
                c.setFill(); NSBezierPath(ovalIn: NSRect(x: 24 + i * 30, y: Int(rect.height) - 38, width: 18, height: 18)).fill()
            }
            let title: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 64, weight: .bold), .foregroundColor: NSColor.white]
            ("Release notes" as NSString).draw(at: NSPoint(x: 360, y: rect.height - 170), withAttributes: title)
            let palette: [NSColor] = [.systemPink, .systemTeal, .systemIndigo, .systemOrange, .systemGray]
            for line in 0..<18 {
                let y = rect.height - 230 - CGFloat(line) * 40
                var x: CGFloat = 360 + CGFloat((line % 4) * 40)
                for seg in 0..<3 {
                    let w = CGFloat(60 + ((line * 37 + seg * 53) % 220))
                    palette[(line + seg) % palette.count].withAlphaComponent(0.85).setFill()
                    NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: 16), xRadius: 8, yRadius: 8).fill()
                    x += w + 18
                }
            }
            for row in 0..<12 {
                NSColor(white: 1, alpha: row == 2 ? 0.5 : 0.18).setFill()
                NSBezierPath(roundedRect: NSRect(x: 30, y: rect.height - 110 - CGFloat(row) * 44, width: CGFloat(120 + (row * 29) % 120), height: 14),
                             xRadius: 7, yRadius: 7).fill()
            }
        }
    }

    /// A bright landing-page mock: big headline bar, button and a soft gradient card.
    static func writeLanding(to url: URL) {
        write(to: url, size: NSSize(width: 1400, height: 1000)) { rect in
            NSGradient(colors: [NSColor(red: 0.98, green: 0.96, blue: 0.93, alpha: 1), NSColor(red: 0.93, green: 0.92, blue: 0.98, alpha: 1)])?
                .draw(in: rect, angle: -90)
            NSColor(white: 0.1, alpha: 1).setFill()
            NSBezierPath(roundedRect: NSRect(x: 120, y: 700, width: 760, height: 70), xRadius: 35, yRadius: 35).fill()
            NSBezierPath(roundedRect: NSRect(x: 120, y: 610, width: 520, height: 70), xRadius: 35, yRadius: 35).fill()
            NSColor(white: 0.45, alpha: 1).setFill()
            NSBezierPath(roundedRect: NSRect(x: 120, y: 540, width: 600, height: 22), xRadius: 11, yRadius: 11).fill()
            NSColor(red: 0.25, green: 0.35, blue: 0.95, alpha: 1).setFill()
            NSBezierPath(roundedRect: NSRect(x: 120, y: 430, width: 240, height: 70), xRadius: 35, yRadius: 35).fill()
            NSGradient(colors: [.systemPink, .systemOrange, .systemYellow])?
                .draw(in: NSBezierPath(roundedRect: NSRect(x: 900, y: 200, width: 400, height: 520), xRadius: 48, yRadius: 48), angle: 60)
        }
    }

    private static func write(to url: URL, size: NSSize, draw: @escaping (NSRect) -> Void) {
        let image = NSImage(size: size, flipped: false) { rect in draw(rect); return true }
        if let tiff = image.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
            try? png.write(to: url)
        }
    }
}
