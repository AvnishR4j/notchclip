import AppKit
import NotchClipCore
import SwiftUI

/// Clicks and drags on a card. SwiftUI's own drag carries a single item, so this uses AppKit's,
/// which can take every picked card along.
struct CardPointer: NSViewRepresentable {
    let item: ClipItem
    let actions: PanelActions

    func makeNSView(context: Context) -> CardPointerView { CardPointerView(item: item, actions: actions) }

    func updateNSView(_ view: CardPointerView, context: Context) {
        view.item = item
        view.actions = actions
    }
}

final class CardPointerView: NSView, NSDraggingSource {
    var item: ClipItem
    var actions: PanelActions
    private var pressed: NSEvent?

    init(item: ClipItem, actions: PanelActions) {
        self.item = item
        self.actions = actions
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    /// Right and Control clicks go through to the card's menu.
    override func hitTest(_ point: NSPoint) -> NSView? {
        if let event = NSApp.currentEvent {
            let menuClick = event.type == .leftMouseDown && event.modifierFlags.contains(.control)
            if menuClick || event.type == .rightMouseDown || event.type == .rightMouseUp { return nil }
        }
        return super.hitTest(point)
    }

    override func mouseDown(with event: NSEvent) { pressed = event }

    override func mouseUp(with event: NSEvent) {
        guard let start = pressed else { return }
        pressed = nil
        guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        actions.click(item, start.modifierFlags)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = pressed else { return }
        let moved = hypot(event.locationInWindow.x - start.locationInWindow.x, event.locationInWindow.y - start.locationInWindow.y)
        guard moved > 4 else { return }
        pressed = nil
        let items = actions.dragged(item)
        let writers = ClipExport.writers(for: items)
        guard !writers.isEmpty else { return }
        let pictures = DragPicture.images(for: items, first: item, count: writers.count)
        let dragging = writers.enumerated().map { index, writer in
            let entry = NSDraggingItem(pasteboardWriter: writer)
            // A slightly fanned pile, starting where the card is.
            let step = CGFloat(min(index, 3)) * 4
            let origin = NSPoint(x: bounds.midX - NotchModel.cardSize.width / 2 + step, y: bounds.midY - NotchModel.cardSize.height / 2 - step)
            entry.setDraggingFrame(NSRect(origin: origin, size: NotchModel.cardSize), contents: pictures[index])
            return entry
        }
        actions.dragBegan()
        let session = beginDraggingSession(with: dragging, event: start, source: self)
        session.draggingFormation = writers.count > 1 ? .pile : .default
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        actions.dragEnded(!operation.isEmpty)
    }
}

/// The little pictures under the pointer during a drag.
@MainActor
private enum DragPicture {
    static func images(for items: [ClipItem], first: ClipItem, count: Int) -> [NSImage] {
        // The grabbed card on top; a pile shows only a few, so the rest share one picture.
        let ordered = [first] + items.filter { $0.id != first.id }
        let top = render(ordered[0], badge: items.count > count ? items.count : nil)
        let under = ordered.dropFirst().prefix(5).map { render($0, badge: nil) }
        let all = [top] + under
        return (0..<count).map { all[min($0, all.count - 1)] }
    }

    /// `badge` is for texts that travel joined as one item; the system counts separate items itself.
    private static func render(_ item: ClipItem, badge: Int?) -> NSImage {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        let renderer = ImageRenderer(content:
            CardBody(item: item, revealed: false)
                .frame(width: NotchModel.cardSize.width, height: NotchModel.cardSize.height)
                .background(Color(white: 0.11))
                .clipShape(shape)
                .overlay(shape.strokeBorder(Color.white.opacity(0.18), lineWidth: 0.5))
                .overlay(alignment: .topTrailing) {
                    if let badge {
                        Text("\(badge)")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .frame(minWidth: 20, minHeight: 20)
                            .background(Color(nsColor: .systemBlue), in: Capsule())
                            .padding(6)
                    }
                }
                .environment(\.colorScheme, .dark))
        renderer.scale = 2
        return renderer.nsImage ?? NSImage(size: NotchModel.cardSize)
    }
}
