import AppKit
import NotchClipCore
import SwiftUI

/// `NotchClip --render-demo <folder> [part/of] [--at 1.5,3.2]`: draws the README demo, 60 frames a second.
///
/// The cards, icons, chips and island are the app's own views, with made-up items. A small simulation
/// runs first: a pointer follows a script, and opening, hovering, searching and filtering follow from
/// where it is, using the app's own timings and springs. Each frame is then drawn from the simulation,
/// so nothing depends on how fast the Mac draws, and several processes can each draw a share.
@MainActor
enum DemoFilm {
    static let fps = 60.0
    static let duration = 17.7
    /// The part of the screen in view, in screen points, and how much larger it is drawn.
    static let stage = CGSize(width: 960, height: 540)
    static let zoom: CGFloat = 2
    /// Where the display starts, below the lid's edge and bezel.
    static let displayTop: CGFloat = 24

    static func run(arguments: [String]) -> Int32 {
        NSApplication.shared.setActivationPolicy(.accessory)
        let out = URL(fileURLWithPath: arguments[0], isDirectory: true)
        let wideDir = out.appendingPathComponent("frames"), smallDir = out.appendingPathComponent("gif-frames")
        for dir in [wideDir, smallDir] { try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("NotchClipDemo-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }

        let items = DemoArt.items(in: temp)
        let film = DemoSimulation(items: items).run()
        let clock = DemoClock(film[0])
        let frame = DemoCanvas(view: DemoStage(items: items, clock: clock, wallpaper: DemoArt.wallpaper(size: stage, scale: 4)),
                               size: CGSize(width: stage.width * zoom, height: stage.height * zoom))

        var indexes = Array(film.indices)
        if let at = arguments.firstIndex(of: "--at"), at + 1 < arguments.count {
            indexes = arguments[at + 1].split(separator: ",").compactMap { Double($0) }.map { min(film.count - 1, Int($0 * fps)) }
        } else if arguments.count > 1 {
            let share = arguments[1].split(separator: "/").compactMap { Int($0) }
            if share.count == 2 { indexes = indexes.filter { $0 % share[1] == share[0] } }
        }
        for index in indexes {
            autoreleasepool {
                clock.now = film[index]
                guard let picture = frame.draw() else { return }
                let name = String(format: "frame-%05d.png", index)
                let shot = film[index].camera
                DemoCanvas.save(picture, shot: shot, stage: stage, pixels: CGSize(width: 2560, height: 1440), to: wideDir.appendingPathComponent(name))
                if index % 2 == 0 {
                    DemoCanvas.save(picture, shot: shot, stage: stage, pixels: CGSize(width: 960, height: 540), to: smallDir.appendingPathComponent(name))
                }
            }
        }
        print("drew \(indexes.count) of \(film.count) frames")
        return 0
    }
}

// MARK: - Motion

/// The curves SwiftUI uses, as plain functions of time.
enum DemoCurve {
    case snap
    case spring(Double, Double)
    case easeOut(Double)
}

/// A value moving to a target; a spring keeps its speed when the target changes midway.
struct DemoValue {
    private var from: Double, to: Double, speed = 0.0, start = 0.0
    private var curve = DemoCurve.snap

    init(_ value: Double) { from = value; to = value }

    var target: Double { to }

    func at(_ time: Double) -> Double {
        let t = time - start
        guard t > 0 else { return from }
        switch curve {
        case .snap: return to
        case .easeOut(let length):
            return from + (to - from) * Self.bezier(min(1, t / length))
        case .spring(let response, let damping):
            let w0 = 2 * Double.pi / response, decay = damping * w0
            if damping >= 1 { return to + exp(-w0 * t) * (from - to + (speed + w0 * (from - to)) * t) }
            let wd = w0 * (1 - damping * damping).squareRoot()
            let a = from - to, b = (speed + decay * a) / wd
            return to + exp(-decay * t) * (a * cos(wd * t) + b * sin(wd * t))
        }
    }

    mutating func go(to target: Double, _ curve: DemoCurve, at time: Double, delay: Double = 0) {
        guard target != to else { return }
        let value = at(time)
        speed = (value - at(time - 0.001)) / 0.001
        from = value; to = target; start = time + delay; self.curve = curve
        if case .snap = curve { from = target; start = time }
    }

    /// CSS/SwiftUI ease-out: cubic Bézier (0, 0, 0.58, 1).
    private static func bezier(_ x: Double) -> Double {
        var lo = 0.0, hi = 1.0
        for _ in 0..<24 {
            let s = (lo + hi) / 2
            if 3 * (1 - s) * s * s * 0.58 + s * s * s < x { lo = s } else { hi = s }
        }
        let s = (lo + hi) / 2
        return 3 * (1 - s) * s * s + s * s * s
    }
}

/// One hand movement: quick to start, slower to settle, along a slight arc.
private struct DemoMove {
    let start: Double, end: Double, to: CGPoint
    var bend: CGFloat = 0.08

    static func glide(_ x: Double) -> Double {
        let t = 1 - pow(1 - min(max(x, 0), 1), 1.3)
        return t * t * t * (10 - 15 * t + 6 * t * t)
    }

    func point(from: CGPoint, at time: Double) -> CGPoint {
        let p = CGFloat(Self.glide((time - start) / (end - start)))
        let dx = to.x - from.x, dy = to.y - from.y
        let mid = CGPoint(x: from.x + dx / 2 - dy * bend, y: from.y + dy / 2 + dx * bend)
        let q = 1 - p
        return CGPoint(x: q * q * from.x + 2 * q * p * mid.x + p * p * to.x,
                       y: q * q * from.y + 2 * q * p * mid.y + p * p * to.y)
    }
}

/// What part of the stage the viewer sees.
struct DemoShot {
    var scale: CGFloat = 1
    var center = CGPoint(x: 480, y: 270)

    func rect(in stage: CGSize) -> CGRect {
        let w = stage.width / scale, h = stage.height / scale
        return CGRect(x: min(max(center.x - w / 2, 0), stage.width - w), y: min(max(center.y - h / 2, 0), stage.height - h), width: w, height: h)
    }
}

// MARK: - Simulation

struct DemoCard { var x = 0.0, shown = 0.0, rise = 0.0, hover = 0.0, copied = 0.0, picked = 0.0 }
/// A picture being dragged out, or lying on the desktop.
struct DemoFile { let item: ClipItem; var center = CGPoint.zero, size = 1.0, landed = 0.0, opacity = 0.0 }

/// Everything one frame needs.
struct DemoFrameState {
    var camera = DemoShot()
    var open = 0.0, height = 32.0, picking = false
    var search = 0.0, filters = 0.0, pinned = 1.0, query = "", caret = 1.0
    var rowY: (search: Double, filter: Double, pinned: Double, cards: Double) = (0, 0, 0, 0)
    var cards: [UUID: DemoCard] = [:]
    var ears = [0.0, 0.0, 0.0]
    var filterGlow = [Double](repeating: 0, count: 6)
    var filterPick = [Double](repeating: 0, count: 6)
    var pointer = CGPoint.zero, press = 0.0, iBeam = false
    var files: [DemoFile] = [], badge = 0.0, shift = 0.0, command = 0.0
    var selection = 0.0, selectionFade = 1.0, editFlash = 0.0
}

/// Plays the script against the app's rules and records every frame.
@MainActor
final class DemoSimulation {
    private let items: [ClipItem]
    private var chipWidths: [UUID: Double] = [:]
    private static let spring = DemoCurve.spring(0.28, 0.86), closeSpring = DemoCurve.spring(0.26, 1)
    private static let hoverSpring = DemoCurve.spring(0.25, 0.8)
    static let width: CGFloat = 520
    static var left: CGFloat { 480 - width / 2 - 12 }
    static let copiedLine = CGRect(x: 256, y: 366.5, width: ceil((DemoArt.copiedText as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 14)]).width) + 1, height: 20)

    init(items: [ClipItem]) {
        self.items = items
        for item in items where item.pinned {
            let chip = PinnedChip(item: item, actions: .none, copied: false, selected: false)
            chipWidths[item.id] = NSHostingView(rootView: chip.fixedSize()).fittingSize.width
        }
    }

    static func earCenter(_ i: Int) -> CGPoint {
        CGPoint(x: left + [35, 544 - 63, 544 - 35][i], y: DemoFilm.displayTop + 16)
    }

    func run() -> [DemoFrameState] {
        let top = DemoFilm.displayTop
        let home = CGPoint(x: 668, y: 452)
        let line = Self.copiedLine
        let lineStart = CGPoint(x: line.minX + 1, y: line.midY), lineEnd = CGPoint(x: line.maxX + 1, y: line.midY + 1)
        func card(_ i: Int, _ rows: CGFloat) -> CGPoint {
            CGPoint(x: Self.left + 27 + CGFloat(i) * 122 + 60, y: top + 34 + rows + 66)
        }
        func filterIcon(_ i: Int) -> CGPoint { CGPoint(x: Self.left + 24 + CGFloat(i) * 38 + 18, y: top + 34 + 13) }
        let moves = [
            DemoMove(start: 0.4, end: 1.15, to: lineStart, bend: -0.06),
            DemoMove(start: 1.28, end: 1.98, to: lineEnd, bend: 0),
            DemoMove(start: 2.55, end: 3.3, to: CGPoint(x: 486, y: top + 17), bend: -0.1),
            DemoMove(start: 3.8, end: 4.35, to: card(1, 50), bend: 0.12),
            // Copied and closed; a short way off, then back for more.
            DemoMove(start: 6.95, end: 7.6, to: CGPoint(x: 548, y: 262), bend: -0.1),
            DemoMove(start: 7.85, end: 8.4, to: CGPoint(x: 492, y: top + 17), bend: -0.1),
            DemoMove(start: 8.65, end: 9.15, to: Self.earCenter(1).applying(.init(translationX: 1, y: 2)), bend: -0.07),
            DemoMove(start: 9.45, end: 10.0, to: filterIcon(4), bend: 0.07),
            DemoMove(start: 10.5, end: 10.95, to: card(0, 34).applying(.init(translationX: 8, y: 6)), bend: 0.12),
            DemoMove(start: 11.45, end: 11.95, to: card(2, 34), bend: 0.1),
            DemoMove(start: 12.35, end: 12.75, to: card(3, 34).applying(.init(translationX: -14, y: 4)), bend: 0.12),
            DemoMove(start: 13.6, end: 14.75, to: CGPoint(x: 846, y: 258), bend: 0.1),
            DemoMove(start: 15.35, end: 16.35, to: home, bend: -0.08),
        ]
        let keys: [(Double, String)] = [(4.95, "i"), (5.08, "in"), (5.2, "inv"), (5.36, "invo"), (5.47, "invoi"), (5.6, "invoic"), (5.75, "invoice")]
        // The long press is the drag.
        let presses = [(1.22, 2.02), (6.5, 6.59), (9.25, 9.34), (10.1, 10.19), (11.1, 11.19), (12.08, 12.17), (12.92, 13.01), (13.45, 14.9), (16.6, 16.69)]
        let shiftHeld = 10.95..<12.32, commandHeld = 12.55..<13.2
        // Where the files land on the desktop.
        let spots = (0..<4).map { CGPoint(x: 868, y: 102 + Double($0) * 92) }
        // Camera: time, scale, centre (it eases between these).
        let shots: [(Double, Double, CGPoint)] = [
            (0, 1.0, CGPoint(x: 480, y: 270)), (0.5, 1.0, CGPoint(x: 480, y: 270)), (2.0, 1.22, CGPoint(x: 470, y: 0)), (2.4, 1.22, CGPoint(x: 470, y: 0)),
            (3.4, 1.38, CGPoint(x: 480, y: 0)), (4.8, 1.38, CGPoint(x: 480, y: 0)), (6.0, 1.46, CGPoint(x: 470, y: 0)),
            (6.6, 1.46, CGPoint(x: 470, y: 0)), (8.4, 1.38, CGPoint(x: 480, y: 0)), (13.3, 1.4, CGPoint(x: 480, y: 0)),
            (14.7, 1.0, CGPoint(x: 480, y: 270)), (18, 1.0, CGPoint(x: 480, y: 270)),
        ]

        // App state.
        var isOpen = false, searchActive = false, query = "", filterRow = false, filter = ClipFilter.all
        var copied: UUID?, hovered: UUID?, closeAt: Double?, outsideSince: Double?, shownReset: Double?
        var order = items, chosen = ClipSelection(), dragging: [ClipItem] = []
        // Moving values.
        var open = DemoValue(0), height = DemoValue(32), press = DemoValue(0)
        var search = DemoValue(0), filters = DemoValue(0), pinnedRow = DemoValue(1)
        var ySearch = DemoValue(0), yFilter = DemoValue(0), yPinned = DemoValue(0), yCards = DemoValue(0)
        var x: [UUID: DemoValue] = [:], shown: [UUID: DemoValue] = [:], rise: [UUID: DemoValue] = [:]
        var hover: [UUID: DemoValue] = [:], check: [UUID: DemoValue] = [:], ring: [UUID: DemoValue] = [:]
        var gather = DemoValue(0), land = DemoValue(0), badge = DemoValue(0), files = DemoValue(0), shift = DemoValue(0), command = DemoValue(0)
        var ears = [DemoValue](repeating: DemoValue(0), count: 3)
        var glow = [DemoValue](repeating: DemoValue(0), count: 6), pick = glow
        pick[0] = DemoValue(1)
        var edit = DemoValue(0), selection = DemoValue(1)

        for item in items {
            x[item.id] = DemoValue(0); shown[item.id] = DemoValue(1); rise[item.id] = DemoValue(0)
            hover[item.id] = DemoValue(0); check[item.id] = DemoValue(0); ring[item.id] = DemoValue(0)
        }

        func layout(_ t: Double, _ curve: DemoCurve, heightCurve: DemoCurve = DemoSimulation.spring) {
            let visible = order.filter { HistoryLogic.matches($0, query: query, filter: filter) }
            var chipX = 0.0, index = 0
            var pinnedVisible = false, cardsVisible = false
            for item in order {
                let here = visible.contains { $0.id == item.id }
                let hidden = shown[item.id]!.target == 0
                if here {
                    let target: Double
                    if item.pinned { target = chipX; chipX += chipWidths[item.id]! + 6; pinnedVisible = true }
                    else { target = Double(index) * 122; index += 1; cardsVisible = true }
                    // Something that appears does so in place; the rest slide to make room.
                    x[item.id]!.go(to: target, hidden ? .snap : curve, at: t)
                }
                shown[item.id]!.go(to: here ? 1 : 0, curve, at: t)
            }
            var y = 34.0
            ySearch.go(to: y, .snap, at: t)
            if searchActive { y += 30 }
            yFilter.go(to: y, filterRow && filters.target == 1 ? curve : .snap, at: t)
            if filterRow { y += 34 }
            yPinned.go(to: y, pinnedRow.target == 1 ? curve : .snap, at: t)
            if pinnedVisible { y += 36 }
            yCards.go(to: y, curve, at: t)
            y += (cardsVisible ? 104 : 64) + 12
            pinnedRow.go(to: pinnedVisible ? 1 : 0, curve, at: t)
            search.go(to: searchActive ? 1 : 0, curve, at: t)
            filters.go(to: filterRow ? 1 : 0, curve, at: t)
            height.go(to: y, heightCurve, at: t)
        }
        layout(0, .snap, heightCurve: .snap)

        func close(_ t: Double) {
            guard isOpen else { return }
            isOpen = false; closeAt = nil; shownReset = t + 0.3
            open.go(to: 0, Self.closeSpring, at: t)
            for id in check.keys { check[id]!.go(to: 0, .easeOut(0.18), at: t) }
            if let id = copied, let i = order.firstIndex(where: { $0.id == id }) { order.insert(order.remove(at: i), at: order.firstIndex { !$0.pinned }!) }
            copied = nil
            searchActive = false; query = ""
        }

        var film: [DemoFrameState] = []
        var pointer = home, anchor = home, moveIndex = 0
        var pressed = false, keyIndex = 0, lastPointer = home, copyDone = false
        let steps = 4
        let count = Int(DemoFilm.duration * DemoFilm.fps)
        for frame in 0..<count {
            for sub in 0..<steps {
                let t = (Double(frame) + Double(sub) / Double(steps)) / DemoFilm.fps
                // Pointer.
                if moveIndex < moves.count, t >= moves[moveIndex].start {
                    pointer = moves[moveIndex].point(from: anchor, at: t)
                    if t >= moves[moveIndex].end { anchor = moves[moveIndex].to; pointer = anchor; moveIndex += 1 }
                }
                let speed = hypot(pointer.x - lastPointer.x, pointer.y - lastPointer.y) * DemoFilm.fps * Double(steps)
                lastPointer = pointer

                // Copying in the other app flashes its Edit menu.
                if t >= 2.3, !copyDone {
                    copyDone = true
                    edit.go(to: 1, .snap, at: t)
                }
                if t >= 2.44 { edit.go(to: 0, .easeOut(0.1), at: t) }

                // Opening and closing, by the controller's rules.
                let closedZone = CGRect(x: 480 - 193.0 / 2 - 20, y: top - 2, width: 233, height: 42)
                let openZone = CGRect(x: Self.left, y: top - 2, width: 544, height: 34 + height.target).insetBy(dx: -6, dy: -6)
                if !isOpen, copied == nil, closedZone.contains(pointer), speed < 1400 {
                    isOpen = true
                    open.go(to: 1, Self.spring, at: t)
                    for item in items { rise[item.id] = DemoValue(0) }
                    for (i, item) in order.filter({ !$0.pinned }).enumerated() {
                        rise[item.id]!.go(to: 1, Self.spring, at: t, delay: Double(min(i, 10)) * 0.02)
                    }
                } else if isOpen {
                    if openZone.contains(pointer) || !dragging.isEmpty { outsideSince = nil }
                    else if outsideSince == nil { outsideSince = t }
                    if let since = outsideSince, t - since >= 0.18 { close(t); outsideSince = nil }
                }
                if let at = closeAt, t >= at { close(t) }
                if let at = shownReset, t >= at, !isOpen {
                    shownReset = nil
                    layout(t, .snap, heightCurve: .snap)
                    for item in items { rise[item.id] = DemoValue(0) }
                }

                // Typing.
                if keyIndex < keys.count, t >= keys[keyIndex].0 {
                    let first = !searchActive
                    searchActive = true
                    query = keys[keyIndex].1
                    keyIndex += 1
                    layout(t, first ? Self.spring : .snap)
                }

                // Hover.
                let local = CGPoint(x: pointer.x - Self.left, y: pointer.y - top)
                hovered = nil
                if isOpen, dragging.isEmpty {
                    for item in items where !item.pinned && shown[item.id]!.target == 1 {
                        let rect = CGRect(x: 27 + x[item.id]!.target, y: yCards.target, width: 112, height: 104)
                        if rect.contains(local) { hovered = item.id }
                    }
                }
                for id in hover.keys { hover[id]!.go(to: id == hovered || id == copied ? 1 : 0, Self.hoverSpring, at: t) }
                var overFilter: Int?
                for i in 0..<3 {
                    let c = Self.earCenter(i)
                    let over = isOpen && abs(pointer.x - c.x) < 13 && abs(pointer.y - c.y) < 13
                    let active = (i == 0 && searchActive) || (i == 1 && filterRow)
                    ears[i].go(to: over || active ? 1 : 0, .easeOut(0.12), at: t)
                    if over, pressedNow(t, presses), !pressed {
                        if i == 0 { searchActive.toggle(); query = "" }
                        if i == 1 { filterRow.toggle() }
                        layout(t, Self.spring)
                    }
                }
                if isOpen, filterRow {
                    for i in 0..<6 where CGRect(x: 24 + Double(i) * 38, y: yFilter.target, width: 34, height: 24).contains(local) { overFilter = i }
                }
                for i in 0..<6 { glow[i].go(to: overFilter == i ? 1 : 0, .easeOut(0.12), at: t) }

                // Clicks.
                let down = pressedNow(t, presses)
                if down, !pressed {
                    if let i = overFilter {
                        filter = filter.tapping(ClipFilter.allCases[i])
                        layout(t, .easeOut(0.15))
                        for k in 0..<6 { pick[k].go(to: ClipFilter.allCases[k] == filter ? 1 : 0, .easeOut(0.12), at: t) }
                    } else if let id = hovered, shiftHeld.contains(t) || commandHeld.contains(t) {
                        let cards = order.filter { !$0.pinned && shown[$0.id]!.target == 1 }.map(\.id)
                        if shiftHeld.contains(t) { chosen.extend(to: id, from: nil, in: cards) } else { chosen.toggle(id) }
                        for card in cards { ring[card]!.go(to: chosen.contains(card) ? 1 : 0, Self.hoverSpring, at: t) }
                    } else if let id = hovered, chosen.contains(id) {
                        dragging = order.filter { chosen.contains($0.id) }
                        gather.go(to: 1, .spring(0.42, 0.9), at: t, delay: 0.17)
                        files.go(to: 1, .easeOut(0.12), at: t, delay: 0.17)
                        badge.go(to: 1, .easeOut(0.15), at: t, delay: 0.3)
                    } else if let id = hovered {
                        copied = id
                        check[id]!.go(to: 1, .easeOut(0.18), at: t)
                        closeAt = t + 0.15
                    } else if !isOpen, t > 14 {
                        selection.go(to: 0, .easeOut(0.12), at: t)
                        files.go(to: 0, .easeOut(0.35), at: t, delay: 0.25)
                    }
                }
                if !down, pressed, !dragging.isEmpty {
                    dragging = []
                    chosen.clear()
                    for id in ring.keys { ring[id]!.go(to: 0, Self.hoverSpring, at: t) }
                    land.go(to: 1, .spring(0.45, 0.85), at: t)
                    badge.go(to: 0, .easeOut(0.12), at: t)
                }
                command.go(to: commandHeld.contains(t) ? 1 : 0, .easeOut(0.15), at: t)
                shift.go(to: shiftHeld.contains(t) ? 1 : 0, .easeOut(0.15), at: t)
                pressed = down
                press.go(to: down ? 1 : 0, .easeOut(0.09), at: t)

                guard sub == 0 else { continue }
                var s = DemoFrameState()
                s.camera = Self.camera(shots, at: t)
                s.open = open.at(t); s.height = height.at(t)
                s.search = search.at(t); s.filters = filters.at(t); s.pinned = pinnedRow.at(t)
                s.query = query
                // The caret stays lit while typing, then breathes.
                let sinceKey = keyIndex > 0 ? t - keys[keyIndex - 1].0 : 0
                s.caret = sinceKey < 0.45 ? 1 : 0.5 + 0.5 * cos((sinceKey - 0.45) / 0.55 * .pi)
                s.rowY = (ySearch.at(t), yFilter.at(t), yPinned.at(t), yCards.at(t))
                for item in items {
                    s.cards[item.id] = DemoCard(x: x[item.id]!.at(t), shown: shown[item.id]!.at(t), rise: rise[item.id]!.at(t),
                                                hover: hover[item.id]!.at(t), copied: check[item.id]!.at(t), picked: ring[item.id]!.at(t))
                }
                s.picking = !chosen.isEmpty
                s.shift = shift.at(t); s.command = command.at(t); s.badge = badge.at(t)
                if files.at(t) > 0.001 {
                    // The pile gathers from the cards under the pointer, then spreads out where it's dropped.
                    let hand = t < 14.91 ? pointer : CGPoint(x: 846, y: 258)
                    let pictures = items.filter { $0.kind == .screenshot }.prefix(4), g = gather.at(t), l = land.at(t)
                    s.files = pictures.enumerated().map { i, item in
                        let home = CGPoint(x: Self.left + 27 + Double(i) * 122 + 56, y: top + 68 + 52)
                        let back = Double(3 - i) * 5
                        let pile = CGPoint(x: hand.x + back, y: hand.y - back)
                        func mix(_ a: CGFloat, _ b: CGFloat, _ p: Double) -> CGFloat { a + (b - a) * p }
                        return DemoFile(item: item, center: CGPoint(x: mix(mix(home.x, pile.x, g), spots[i].x, l), y: mix(mix(home.y, pile.y, g), spots[i].y, l)),
                                        size: 1 - 0.46 * l, landed: l, opacity: files.at(t))
                    }
                }
                s.ears = ears.map { $0.at(t) }
                s.filterGlow = glow.map { $0.at(t) }; s.filterPick = pick.map { $0.at(t) }
                s.pointer = pointer; s.press = press.at(t)
                s.iBeam = !isOpen && line.insetBy(dx: -60, dy: -34).contains(pointer) && t < 3.2
                s.selection = t < 1.22 ? 0 : (t < 2.02 ? Double(min(max((pointer.x - line.minX) / line.width, 0), 1)) : 1)
                s.selectionFade = selection.at(t)
                s.editFlash = edit.at(t)
                film.append(s)
            }
        }
        return film
    }

    private func pressedNow(_ t: Double, _ presses: [(Double, Double)]) -> Bool {
        presses.contains { t >= $0.0 && t < $0.1 }
    }

    private static func camera(_ shots: [(Double, Double, CGPoint)], at t: Double) -> DemoShot {
        let next = shots.firstIndex { $0.0 > t } ?? shots.count - 1
        let a = shots[max(0, next - 1)], b = shots[next]
        let x = min(max((t - a.0) / (b.0 - a.0), 0), 1)
        let p = x * x * x * (10 - 15 * x + 6 * x * x)
        return DemoShot(scale: CGFloat(a.1 + (b.1 - a.1) * p),
                        center: CGPoint(x: a.2.x + (b.2.x - a.2.x) * p, y: a.2.y + (b.2.y - a.2.y) * p))
    }
}

extension PanelActions {
    /// Does nothing: the demo's items can't be acted on.
    static var none: PanelActions {
        PanelActions(copy: { _ in }, togglePin: { _ in }, delete: { _ in }, reveal: { _ in },
                     clearAll: {}, undoClear: {})
    }
}

// MARK: - Drawing

@MainActor
@Observable
final class DemoClock {
    var now: DemoFrameState
    init(_ state: DemoFrameState) { now = state }
}

private struct DemoStage: View {
    let items: [ClipItem]
    let clock: DemoClock
    let wallpaper: NSImage

    var body: some View {
        let s = clock.now
        ZStack(alignment: .topLeading) {
            Color(red: 0.035, green: 0.037, blue: 0.045)
            // The lid's edge, then the bezel, then the display.
            Rectangle().fill(LinearGradient(colors: [Color(white: 0.34), Color(white: 0.15)], startPoint: .top, endPoint: .bottom))
                .frame(height: 3).offset(y: 9)
            Color.black.frame(height: 40).offset(y: 12)
            ZStack(alignment: .topLeading) {
                Image(nsImage: wallpaper).resizable().frame(width: 960, height: 540)
                DemoWindow(state: s).offset(x: 190, y: 234)
                DemoMenuBar(editFlash: s.editFlash)
            }
            .frame(width: 960, height: 540 - DemoFilm.displayTop, alignment: .topLeading)
            .clipped()
            .offset(y: DemoFilm.displayTop)
            DemoIsland(items: items, state: s)
                .frame(width: 960, alignment: .top)
                .offset(y: DemoFilm.displayTop)
            ForEach(s.files, id: \.item.id) { file in
                DemoFileView(file: file).position(file.center).opacity(file.opacity)
            }
            if s.badge > 0.001 {
                Text("4")
                    .font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 19, height: 19)
                    .background(Circle().fill(Color(red: 0.93, green: 0.23, blue: 0.2)))
                    .opacity(s.badge)
                    .position(x: s.pointer.x + 20, y: s.pointer.y + 22)
            }
            ForEach([("shift", s.shift), ("command", s.command)].filter { $0.1 > 0.001 }, id: \.0) { symbol, shown in
                Image(systemName: symbol)
                    .font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 24, height: 22)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color(white: 0.2)))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(.white.opacity(0.3), lineWidth: 0.5))
                    .shadow(color: .black.opacity(0.4), radius: 3, y: 1)
                    .opacity(shown)
                    .position(x: s.pointer.x + 26, y: s.pointer.y + 24)
            }
            DemoPointer(iBeam: s.iBeam, press: s.press)
                .offset(x: s.pointer.x, y: s.pointer.y)
        }
        .frame(width: 960, height: 540, alignment: .topLeading)
        .clipped()
        .scaleEffect(DemoFilm.zoom, anchor: .topLeading)
        .frame(width: 960 * DemoFilm.zoom, height: 540 * DemoFilm.zoom, alignment: .topLeading)
        .environment(\.colorScheme, .dark)
        .environment(\.flatRendering, true)
    }
}

/// A card in the hand, turning into a file on the desktop.
private struct DemoFileView: View {
    let file: DemoFile

    var body: some View {
        let landed = min(max(file.landed, 0), 1)
        let shape = RoundedRectangle(cornerRadius: 14 - 6 * landed, style: .continuous)
        CardBody(item: file.item, revealed: false)
            .frame(width: 112, height: 104)
            .clipShape(shape)
            .overlay(shape.strokeBorder(.white.opacity(0.2), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.35), radius: 8 - 4 * landed, y: 3)
            .scaleEffect(file.size)
            .overlay(alignment: .bottom) {
                Text(ExportName.picture(kind: file.item.kind, date: file.item.date))
                    .font(.system(size: 11, weight: .medium)).foregroundStyle(.white)
                    .lineLimit(1).truncationMode(.middle)
                    .shadow(color: .black.opacity(0.6), radius: 1.5, y: 0.5)
                    .frame(width: 124)
                    .offset(y: -6)
                    .opacity(landed * landed)
            }
    }
}

/// The island and panel, laid out as `NotchRootView` and `PanelView` do, with each value taken from the simulation.
private struct DemoIsland: View {
    let items: [ClipItem]
    let state: DemoFrameState

    var body: some View {
        ZStack(alignment: .top) {
            // The notch itself, then the app's own island coming out from behind it.
            IslandShape(ear: 6, bottomRadius: 10).fill(Color.black).frame(width: 197, height: 32)
            panel
                .frame(width: 544, height: state.height, alignment: .topLeading)
                .scaleEffect(0.96 + 0.04 * state.open, anchor: .top)
                .modifier(IslandOutline(openness: state.open, openHeight: state.height, openWidth: 520,
                                        closedWidth: 185, closedHeight: 32, behindNotch: true))
        }
    }

    private var panel: some View {
        ZStack(alignment: .topLeading) {
            ear(0, "magnifyingglass").offset(x: 22, y: 3)
            ear(1, "line.3.horizontal.decrease").offset(x: 544 - 76, y: 3)
            ear(2, "xmark").offset(x: 544 - 48, y: 3)
            if state.search > 0.001 {
                SearchLine(query: state.query, caret: state.caret)
                    .frame(width: 496)
                    .opacity(state.search)
                    .offset(x: 24, y: state.rowY.search - 20 * (1 - state.search))
            }
            if state.filters > 0.001 {
                HStack(spacing: 4) {
                    ForEach(Array(ClipFilter.allCases.enumerated()), id: \.offset) { i, filter in
                        let pick = state.filterPick[i], glow = state.filterGlow[i] * (1 - pick)
                        ZStack {
                            FilterIcon(filter: filter, selected: false, action: {}).opacity(1 - max(pick, glow))
                            FilterIcon(filter: filter, selected: true, action: {}).opacity(max(pick, glow * 0.6))
                        }
                        .compositingGroup()
                    }
                }
                .opacity(state.filters)
                .offset(x: 24, y: state.rowY.filter - 24 * (1 - state.filters))
            }
            ZStack(alignment: .topLeading) {
                ForEach(items.filter(\.pinned)) { item in
                    let c = state.cards[item.id]!
                    PinnedChip(item: item, actions: .none, copied: false, selected: false)
                        .fixedSize()
                        .opacity(c.shown)
                        .offset(x: 2 + c.x)
                }
            }
            .frame(width: 496, height: 26, alignment: .topLeading)
            .modifier(EdgeFade())
            .offset(x: 24, y: state.rowY.pinned)
            ZStack(alignment: .topLeading) {
                ForEach(items.filter { !$0.pinned }) { item in card(item) }
            }
            .frame(width: 496, height: 110, alignment: .topLeading)
            .modifier(EdgeFade())
            .offset(x: 24, y: state.rowY.cards - 3)
        }
    }

    private func ear(_ i: Int, _ symbol: String) -> some View {
        ZStack {
            EarButton(symbol: symbol, active: false, help: "", action: {}).opacity(1 - state.ears[i])
            EarButton(symbol: symbol, active: true, help: "", action: {}).opacity(state.ears[i])
        }
        .compositingGroup()
    }

    /// A real card in its three looks (resting, hovered, copied), faded between.
    private func card(_ item: ClipItem) -> some View {
        let c = state.cards[item.id]!
        let scale = 1 + 0.03 * c.hover
        func look(hovered: Bool, copied: Bool, picked: Bool = false) -> some View {
            CardView(item: item, index: 0, shown: true, actions: .none, copied: copied, selected: false,
                     picked: picked, picking: picked || state.picking)
                .environment(\.forcedHoverID, hovered ? item.id : nil)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.black).scaleEffect(hovered ? 1.03 : 1))
                .compositingGroup()
                .scaleEffect(hovered ? scale / 1.03 : scale)
        }
        return ZStack {
            look(hovered: false, copied: false)
            look(hovered: true, copied: false).opacity(min(max(c.hover, 0), 1))
            look(hovered: true, copied: true).opacity(min(max(c.copied, 0), 1))
            if c.picked > 0.001 {
                ZStack {
                    look(hovered: false, copied: false, picked: true)
                    look(hovered: true, copied: false, picked: true).opacity(min(max(c.hover, 0), 1))
                }
                .opacity(min(max(c.picked, 0), 1))
            }
        }
        .frame(width: 112, height: 104)
        .opacity(c.shown * min(max(c.rise, 0), 1))
        .offset(x: 3 + c.x, y: 3 + 6 * (1 - c.rise))
    }
}

/// The soft right edge the panel's rows have.
private struct EdgeFade: ViewModifier {
    func body(content: Content) -> some View {
        content.clipped().mask {
            HStack(spacing: 0) {
                Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: 28)
            }
        }
    }
}

private struct DemoMenuBar: View {
    let editFlash: Double

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(["Writer", "File", "Edit", "Format", "View"].enumerated()), id: \.offset) { i, title in
                Text(title)
                    .font(.system(size: 13, weight: i == 0 ? .bold : .medium))
                    .padding(.horizontal, 9).frame(height: 22)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(.white.opacity(title == "Edit" ? 0.22 * editFlash : 0)))
            }
            Spacer()
            HStack(spacing: 15) {
                Image(systemName: "battery.75percent").font(.system(size: 15))
                Image(systemName: "wifi").font(.system(size: 13, weight: .medium))
                Image(systemName: "switch.2").font(.system(size: 12, weight: .medium))
                Text("Mon 9:41").font(.system(size: 13, weight: .medium))
            }
            .padding(.trailing, 9)
        }
        .foregroundStyle(.white.opacity(0.92))
        .padding(.horizontal, 12)
        .frame(width: 960, height: 32)
        .background(Color.black.opacity(0.14))
    }
}

/// A simple made-up text editor behind the panel, where the demo copies a line.
private struct DemoWindow: View {
    let state: DemoFrameState

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            ZStack {
                HStack(spacing: 8) {
                    ForEach([Color(red: 1, green: 0.37, blue: 0.34), Color(red: 1, green: 0.74, blue: 0.18), Color(red: 0.16, green: 0.78, blue: 0.25)], id: \.self) {
                        Circle().fill($0).frame(width: 12, height: 12)
                    }
                    Spacer()
                }
                .padding(.leading, 14)
                Text("Project notes").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white.opacity(0.75))
            }
            .frame(height: 38)
            Rectangle().fill(.white.opacity(0.07)).frame(height: 0.5)
            VStack(alignment: .leading, spacing: 0) {
                line("Website launch", size: 20, weight: .bold, opacity: 0.95, height: 30)
                line("Final layouts are approved.", height: 25)
                ZStack(alignment: .leading) {
                    Rectangle().fill(Color(red: 0.22, green: 0.42, blue: 0.78))
                        .frame(width: DemoSimulation.copiedLine.width * state.selection, height: 20)
                        .opacity(state.selectionFade)
                    line(DemoArt.copiedText, height: 25)
                }
                line("Export the icon set at 2x.", height: 25)
                line("Book the studio for the product photos.", height: 25)
                line("Draft the launch email.", height: 25)
            }
            .padding(.leading, 66)
            .padding(.top, 18)
            Spacer(minLength: 0)
        }
        .frame(width: 580, height: 420, alignment: .topLeading)
        .background(shape.fill(Color(red: 0.105, green: 0.108, blue: 0.13)))
        .clipShape(shape)
        .overlay(shape.strokeBorder(.white.opacity(0.13), lineWidth: 0.5))
        .background(shape.fill(.black).shadow(color: .black.opacity(0.5), radius: 28, y: 14))
    }

    private func line(_ text: String, size: CGFloat = 14, weight: Font.Weight = .regular, opacity: Double = 0.8, height: CGFloat) -> some View {
        Text(text).font(.system(size: size, weight: weight)).foregroundStyle(.white.opacity(opacity)).fixedSize().frame(height: height)
    }
}

/// The pointer, drawn from scratch: an arrow, or an I-beam over text. Its hot spot is the origin.
private struct DemoPointer: View {
    let iBeam: Bool
    let press: Double

    var body: some View {
        ZStack(alignment: .topLeading) {
            if iBeam {
                Path { p in
                    p.move(to: CGPoint(x: -3, y: -8)); p.addQuadCurve(to: CGPoint(x: 0, y: -6.5), control: CGPoint(x: -0.5, y: -8))
                    p.addQuadCurve(to: CGPoint(x: 3, y: -8), control: CGPoint(x: 0.5, y: -8))
                    p.move(to: CGPoint(x: 0, y: -6.5)); p.addLine(to: CGPoint(x: 0, y: 6.5))
                    p.move(to: CGPoint(x: -3, y: 8)); p.addQuadCurve(to: CGPoint(x: 0, y: 6.5), control: CGPoint(x: -0.5, y: 8))
                    p.addQuadCurve(to: CGPoint(x: 3, y: 8), control: CGPoint(x: 0.5, y: 8))
                }
                .stroke(Color.white, style: StrokeStyle(lineWidth: 1.3, lineCap: .round))
                .shadow(color: .black.opacity(0.7), radius: 0.8)
            } else {
                Arrow()
                    .fill(Color.black)
                    .overlay(Arrow().stroke(Color.white, style: StrokeStyle(lineWidth: 1.1, lineJoin: .round)))
                    .frame(width: 12, height: 18)
                    .shadow(color: .black.opacity(0.35), radius: 1.5, y: 1)
                    .scaleEffect(1 - 0.1 * press, anchor: .topLeading)
            }
        }
        .frame(width: 1, height: 1, alignment: .topLeading)
    }

    private struct Arrow: Shape {
        func path(in r: CGRect) -> Path {
            var p = Path()
            let points: [(CGFloat, CGFloat)] = [(0, 0), (0, 0.885), (0.31, 0.69), (0.50, 0.99), (0.69, 0.91), (0.50, 0.62), (0.96, 0.62)]
            p.addLines(points.map { CGPoint(x: $0.0 * r.width, y: $0.1 * r.height) })
            p.closeSubpath()
            return p
        }
    }
}

// MARK: - Canvas

/// Draws a view through an off-screen window at 2x, then crops and scales it for the camera.
@MainActor
final class DemoCanvas {
    private let host: NSView
    private let window: NSWindow

    init(view: some View, size: CGSize) {
        let host = NSHostingView(rootView: view)
        host.sizingOptions = []
        host.frame = NSRect(origin: .zero, size: size)
        window = NSWindow(contentRect: NSRect(x: -9000, y: -9000, width: size.width, height: size.height),
                          styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        window.orderFrontRegardless()
        self.host = host
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
    }

    func draw() -> CGImage? {
        RunLoop.main.run(until: Date().addingTimeInterval(0.004))
        host.layoutSubtreeIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return nil }
        host.cacheDisplay(in: host.bounds, to: rep)
        return rep.cgImage
    }

    static func save(_ picture: CGImage, shot: DemoShot, stage: CGSize, pixels: CGSize, to url: URL) {
        guard let ctx = CGContext(data: nil, width: Int(pixels.width), height: Int(pixels.height), bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return }
        ctx.interpolationQuality = .high
        let view = shot.rect(in: stage), k = pixels.width / view.width
        // Core Graphics measures from the bottom left.
        ctx.draw(picture, in: CGRect(x: -view.minX * k, y: pixels.height - (stage.height - view.minY) * k,
                                     width: stage.width * k, height: stage.height * k))
        guard let image = ctx.makeImage(),
              let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { return }
        try? data.write(to: url)
    }
}

// MARK: - Made-up items and pictures

@MainActor
enum DemoArt {
    static let copiedText = "Invoice INV-2048 is due Friday"

    static func items(in folder: URL) -> [ClipItem] {
        let size = CGSize(width: 1120, height: 1040)
        func picture(_ name: String, _ draw: @escaping (NSRect) -> Void) -> String {
            let path = folder.appendingPathComponent(name).path
            let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height), bitsPerSample: 8,
                                       samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            draw(NSRect(origin: .zero, size: size))
            NSGraphicsContext.restoreGraphicsState()
            let image = NSImage(size: NSSize(width: 112, height: 104))
            image.addRepresentation(rep)
            ThumbnailCache.shared.preload(image, for: path)
            return path
        }
        // Time stands still at Monday 9:41, as in the menu bar.
        let now = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 14, hour: 9, minute: 41, second: 20))!
        RelativeTime.frozen = now
        func ago(_ minutes: Double) -> Date { now.addingTimeInterval(-minutes * 60 - 5) }
        let invoice = picture("Screenshot 1.png", drawInvoice), code = picture("Screenshot 2.png", drawCode)
        let hills = picture("Screenshot 4.png", drawHills), poster = picture("Screenshot 3.png", drawPoster)
        return [
            ClipItem(kind: .link, date: ago(3100), text: "https://github.com/", pinned: true, contentKey: "p1"),
            ClipItem(kind: .text, date: ago(3000), text: "Invoice footer", pinned: true, contentKey: "p2"),
            ClipItem(kind: .text, date: ago(0), text: copiedText, contentKey: "t1"),
            ClipItem(kind: .screenshot, date: ago(4), filePath: invoice, ocrText: "Invoice INV-2048 Total", contentKey: "s1"),
            ClipItem(kind: .screenshot, date: ago(12), filePath: hills, ocrText: "", contentKey: "i1"),
            ClipItem(kind: .link, date: ago(25), text: "https://developer.apple.com/design", contentKey: "l1"),
            ClipItem(kind: .screenshot, date: ago(40), filePath: code, ocrText: "", contentKey: "s2"),
            ClipItem(kind: .text, date: ago(60), text: "Design review at 4 pm, room 2", contentKey: "t2"),
            ClipItem(kind: .screenshot, date: ago(75), filePath: poster, ocrText: "", contentKey: "i2"),
            ClipItem(kind: .link, date: ago(90), text: "https://swift.org/documentation", contentKey: "l2"),
        ]
    }

    private static func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> NSColor { NSColor(srgbRed: r, green: g, blue: b, alpha: a) }
    private static func bar(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ color: NSColor) {
        color.setFill()
        NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: h / 2, yRadius: h / 2).fill()
    }
    private static func text(_ s: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, _ weight: NSFont.Weight, _ color: NSColor) {
        (s as NSString).draw(at: NSPoint(x: x, y: y), withAttributes: [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color])
    }

    private static func drawInvoice(_ r: NSRect) {
        rgb(0.97, 0.97, 0.98).setFill(); r.fill()
        let ink = rgb(0.10, 0.11, 0.15), soft = rgb(0.80, 0.82, 0.86), blue = rgb(0.23, 0.40, 0.96)
        blue.setFill(); NSBezierPath(roundedRect: NSRect(x: 112, y: 820, width: 116, height: 116), xRadius: 34, yRadius: 34).fill()
        text("Invoice", 106, 640, 116, .bold, ink)
        text("INV-2048", 688, 662, 64, .medium, rgb(0.45, 0.47, 0.53))
        for i in 0..<2 {
            let y = 540 - CGFloat(i) * 106
            bar(116, y, [420, 340, 480][i], 30, soft)
            bar(860, y, [150, 120, 150][i], 30, rgb(0.62, 0.65, 0.71))
            rgb(0.90, 0.91, 0.93).setFill(); NSRect(x: 116, y: y - 42, width: 894, height: 4).fill()
        }
        text("Total", 112, 262, 84, .semibold, ink)
        text("$1,240", 728, 262, 84, .bold, blue)
    }

    private static func drawCode(_ r: NSRect) {
        rgb(0.10, 0.11, 0.145).setFill(); r.fill()
        let colors = [rgb(0.98, 0.45, 0.62), rgb(0.40, 0.82, 0.92), rgb(0.66, 0.56, 0.98), rgb(0.98, 0.74, 0.42), rgb(0.55, 0.60, 0.70)]
        let rows: [(CGFloat, [CGFloat])] = [(0, [150, 260]), (1, [120, 210, 180]), (1, [260, 130]), (2, [180, 240, 110]), (2, [130, 300]),
                                           (1, [90]), (1, [210, 170, 150]), (2, [280, 120]), (2, [140, 200, 160])]
        for (i, row) in rows.enumerated() {
            var x = 100 + row.0 * 80
            for (j, w) in row.1.enumerated() { bar(x, 900 - CGFloat(i) * 80, w, 30, colors[(i * 2 + j) % 5]); x += w + 32 }
        }
    }

    private static func drawHills(_ r: NSRect) {
        NSGradient(colors: [rgb(0.99, 0.80, 0.55), rgb(0.96, 0.52, 0.48), rgb(0.46, 0.32, 0.62)])!.draw(in: r, angle: 90)
        rgb(1, 0.95, 0.82).setFill(); NSBezierPath(ovalIn: NSRect(x: 660, y: 520, width: 190, height: 190)).fill()
        let hills: [(CGFloat, CGFloat, CGFloat, NSColor)] = [(500, 90, 0.6, rgb(0.55, 0.31, 0.53)), (360, 110, 2.4, rgb(0.34, 0.21, 0.42)), (200, 90, 4.4, rgb(0.16, 0.11, 0.25))]
        for (base, height, phase, color) in hills {
            let p = NSBezierPath()
            p.move(to: .zero)
            for x in stride(from: CGFloat(0), through: r.width, by: 8) {
                p.line(to: NSPoint(x: x, y: base + height * sin(x / 210 + phase) + height * 0.4 * sin(x / 90 + phase * 2)))
            }
            p.line(to: NSPoint(x: r.width, y: 0)); p.close()
            color.setFill(); p.fill()
        }
    }

    private static func drawPoster(_ r: NSRect) {
        NSGradient(colors: [rgb(0.10, 0.28, 0.42), rgb(0.16, 0.62, 0.62)])!.draw(in: r, angle: 60)
        for (i, c) in [rgb(1, 0.82, 0.40), rgb(0.98, 0.50, 0.42), rgb(0.96, 0.95, 0.90)].enumerated() {
            c.setFill()
            NSBezierPath(ovalIn: NSRect(x: 220 + CGFloat(i) * 190, y: 520 - CGFloat(i) * 150, width: 330, height: 330)).fill()
        }
    }

    /// Soft colour fields with a little noise, so the gradients don't show steps once compressed.
    static func wallpaper(size: CGSize, scale: Int) -> NSImage {
        let w = Int(size.width) * scale, h = Int(size.height) * scale
        let glows: [(x: Float, y: Float, r: Float, c: SIMD3<Float>)] = [
            (0.10, 0.95, 0.75, [0.42, 0.22, 0.62]), (0.95, 0.75, 0.70, [0.10, 0.38, 0.62]), (0.62, 0.02, 0.60, [0.20, 0.18, 0.46]), (0.5, 1.1, 0.5, [0.62, 0.26, 0.42]),
        ]
        var bytes = [UInt8](repeating: 255, count: w * h * 4)
        bytes.withUnsafeMutableBufferPointer { buffer in
            let base = UncheckedPointer(buffer.baseAddress!)
            DispatchQueue.concurrentPerform(iterations: h) { row in
                var seed = UInt64(row + 1) &* 0x9E37_79B9_7F4A_7C15
                func noise() -> Float {
                    seed ^= seed << 13; seed ^= seed >> 7; seed ^= seed << 17
                    return Float(seed >> 40) / Float(1 << 24)
                }
                for col in 0..<w {
                    let u = Float(col) / Float(w), v = Float(row) / Float(h)
                    var c = SIMD3<Float>(0.055, 0.06, 0.12)
                    for g in glows {
                        let dx = u - g.x, dy = (v - g.y) * 0.75
                        let d = min(1, (dx * dx + dy * dy).squareRoot() / g.r)
                        let k = 1 - d * d * (3 - 2 * d)
                        c += g.c * k * 0.8
                    }
                    let n = (noise() + noise() - 1) * 3
                    for k in 0..<3 { base.p[(row * w + col) * 4 + k] = UInt8(min(255, max(0, c[k] * 255 + n + 0.5))) }
                }
            }
        }
        let provider = CGDataProvider(data: Data(bytes) as CFData)!
        let image = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: provider, decode: nil,
                            shouldInterpolate: true, intent: .defaultIntent)!
        return NSImage(cgImage: image, size: size)
    }

    private struct UncheckedPointer: @unchecked Sendable {
        let p: UnsafeMutablePointer<UInt8>
        init(_ p: UnsafeMutablePointer<UInt8>) { self.p = p }
    }
}
