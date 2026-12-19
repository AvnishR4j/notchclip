import AppKit
import NotchClipCore
import SwiftUI

/// `NotchClip --check-drag`: clicks and drags cards in the real panel with made-up events and
/// sample items. The drag is always cancelled, never dropped, so no other app can receive anything.
/// Your pointer, clipboard and history aren't used.
@MainActor
enum DragCheck {
    static func run() -> Int32 {
        setvbuf(stdout, nil, _IOLBF, 0)
        NSApplication.shared.setActivationPolicy(.accessory)
        NSApp.finishLaunching()
        let started = Date()
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("NotchClipDrag-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: temp) }
        let suite = "NotchClipDrag.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = HistoryStore(settings: AppSettings(defaults: defaults), baseURL: temp)
        // Newest first: shot 3, note, shot 2, shot 1.
        func picture(_ n: Int, _ kind: ClipKind) {
            let id = UUID(), url = store.newImageURL(for: id)
            let image = NSImage(size: NSSize(width: 300, height: 200), flipped: false) { rect in
                NSColor(hue: CGFloat(n) / 4, saturation: 0.6, brightness: 0.9, alpha: 1).setFill()
                rect.fill()
                return true
            }
            try? NSBitmapImageRep(data: image.tiffRepresentation!)!.representation(using: .png, properties: [:])!.write(to: url)
            store.add(ClipItem(id: id, kind: kind, filePath: url.path, contentKey: "p\(n)", ownsFile: true))
        }
        picture(1, .screenshot); picture(2, .screenshot)
        store.add(ClipItem(kind: .text, text: "A note", contentKey: "t"))
        picture(3, .screenshot)

        defer { ClipExport.cleanUp(newerThan: started) }
        var clicks: [(ClipItem, NSEvent.ModifierFlags)] = [], copies = 0, others = 0, ended: Bool?
        var controller: NotchController!
        var actions = PanelActions(copy: { _ in copies += 1 }, togglePin: { _ in others += 1 }, delete: { _ in others += 1 }, reveal: { _ in }, clearAll: {}, undoClear: {})
        actions.click = { item, flags in
            clicks.append((item, flags))
            if flags.contains(.command) { controller.model.selection.toggle(item.id) }
        }
        actions.dragged = { controller.model.selection.dragged(with: $0, from: controller.model.visibleItems) }
        actions.dragBegan = { controller.model.dragging = true }
        actions.dragEnded = { ended = $0; controller.model.dragging = false }
        controller = NotchController(store: store) { [actions] model in AnyView(PanelView(model: model, store: store, actions: actions).environment(\.forcedHoverID, store.items[0].id)) }
        controller.pointerOverride = CGPoint(x: controller.model.geometry.centerX, y: controller.model.geometry.topY - 60)
        guard let window = controller.window, let host = controller.hostView else { return 1 }
        controller.open(sticky: true)
        Bench.pump(0.8)

        var failures = 0
        func check(_ ok: Bool, _ label: String) { print((ok ? "PASS " : "FAIL ") + label); if !ok { failures += 1 } }
        func pointers(_ view: NSView) -> [CardPointerView] {
            (view as? CardPointerView).map { [$0] } ?? view.subviews.flatMap(pointers)
        }
        let cards = pointers(host).sorted { $0.convert($0.bounds, to: nil).minX < $1.convert($1.bounds, to: nil).minX }
        check(cards.count == 4, "every card takes clicks (\(cards.count))")
        guard cards.count == 4 else { return 1 }
        func send(_ type: NSEvent.EventType, _ point: NSPoint, _ flags: NSEvent.ModifierFlags = []) {
            let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            NSApp.postEvent(event, atStart: false)
            while let next = NSApp.nextEvent(matching: .any, until: Date().addingTimeInterval(0.03), inMode: .default, dequeue: true) { NSApp.sendEvent(next) }
        }
        func center(_ card: CardPointerView) -> NSPoint { card.convert(NSPoint(x: card.bounds.midX, y: card.bounds.midY - 15), to: nil) }
        func click(_ card: CardPointerView, _ flags: NSEvent.ModifierFlags = []) {
            send(.leftMouseDown, center(card), flags)
            send(.leftMouseUp, center(card), flags)
            Bench.pump(0.3)
        }

        click(cards[1], .shift)
        check(clicks.first?.1.contains(.shift) == true, "Shift-click arrives with its key")
        clicks = []
        // The hover buttons sit on top of the click layer and must still get their clicks.
        snapshot(host, "hover")
        let corner = cards[0].convert(cards[0].bounds, to: nil)
        for step in 0..<3 { // delete, pin, copy, from the corner inwards
            let button = NSPoint(x: corner.maxX - 16 - CGFloat(step) * 24, y: corner.maxY - 16)
            send(.leftMouseDown, button); send(.leftMouseUp, button)
            Bench.pump(0.15)
        }
        check(clicks.isEmpty && copies == 1 && others == 2, "the three hover buttons still work")
        click(cards[0])
        check(clicks.count == 1 && clicks[0].1.isDisjoint(with: [.shift, .command]), "plain click arrives as a copy")
        click(cards[0], .command); click(cards[2], .command); click(cards[3], .command)
        let model = controller.model
        check(model.selection.picked(from: model.visibleItems).count == 3 && !model.selection.contains(cards[1].item.id),
              "Command-click picks exactly three cards")
        snapshot(host, "picked")

        let from = center(cards[2])
        send(.leftMouseDown, from)
        // The system tracks the drag from here on; Escape cancels it.
        let began = Date()
        var cancelled = false
        let cancel = Timer(timeInterval: 0.1, repeats: true) { _ in
            MainActor.assumeIsolated {
                guard !cancelled, Date().timeIntervalSince(began) > 0.8 else { return }
                cancelled = true
                NSApp.postEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                 windowNumber: 0, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
                                                 isARepeat: false, keyCode: 53)!, atStart: false)
            }
        }
        RunLoop.main.add(cancel, forMode: .common)
        send(.leftMouseDragged, NSPoint(x: from.x, y: from.y - 12))
        let until = Date().addingTimeInterval(4)
        while ended == nil, Date() < until {
            if let next = NSApp.nextEvent(matching: .any, until: Date().addingTimeInterval(0.02), inMode: .default, dequeue: true) { NSApp.sendEvent(next) }
        }
        cancel.invalidate()
        check(ended == false && model.isOpen && model.selection.ids.count == 3, "a cancelled drag keeps the panel open and the cards picked")
        let board = NSPasteboard(name: .drag)
        let files = (board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? [])
        print("     on the drag pasteboard: \(files.map(\.lastPathComponent))")
        check(files.count == 3 && Set(files).count == 3, "dragging one picked card carries all three")
        check(files.allSatisfy { NSImage(contentsOf: $0) != nil }, "each is a readable picture")
        check(board.pasteboardItems?.allSatisfy { $0.data(forType: .png) != nil } == true, "each also comes as image data")

        let mixed = ClipExport.writers(for: store.items)
        check(mixed.count == 4, "pictures stay separate, text travels with them")
        // Scrolling over a card still moves the row.
        for n in 4...9 { store.add(ClipItem(kind: .text, text: "Note \(n)", contentKey: "n\(n)")) }
        Bench.pump(0.4)
        if let card = pointers(host).first, let scroll = card.enclosingScrollView,
           let wheel = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 0, wheel2: -60, wheel3: 0).flatMap(NSEvent.init(cgEvent:)) {
            let x = scroll.contentView.bounds.minX
            card.scrollWheel(with: wheel)
            Bench.pump(0.4)
            check(scroll.contentView.bounds.minX > x, "scrolling over a card moves the row")
        } else { check(false, "scrolling over a card moves the row") }
        // With HOLD set, another program gets a moment to collect the files as an app would.
        if ProcessInfo.processInfo.environment["HOLD"] != nil { print("holding"); fflush(stdout); Bench.pump(8) }
        print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
        return failures == 0 ? 0 : 1
    }

    /// With SNAPSHOT=<folder>, saves how the panel looks.
    private static func snapshot(_ host: NSView, _ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["SNAPSHOT"], let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
    }
}
