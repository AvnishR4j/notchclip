import Foundation

/// The cards picked for dragging or copying together.
/// "Order" is always what the panel shows right now: filtered, pinned first.
public struct ClipSelection: Equatable, Sendable {
    public private(set) var ids: Set<UUID> = []
    /// Where a range starts: the card picked last on its own.
    public private(set) var anchor: UUID?

    public init() {}

    public var isEmpty: Bool { ids.isEmpty }
    public func contains(_ id: UUID) -> Bool { ids.contains(id) }

    /// Command-click: adds the card, or takes it out again.
    public mutating func toggle(_ id: UUID) {
        if ids.remove(id) == nil {
            ids.insert(id)
            anchor = id
        } else if anchor == id {
            anchor = nil
        }
    }

    /// Shift-click, or Shift with an arrow key: everything from the anchor to `id`.
    /// With no anchor in view it starts at `start`, then at the first picked card, then at `id` itself.
    public mutating func extend(to id: UUID, from start: UUID?, in order: [UUID]) {
        guard let end = order.firstIndex(of: id) else { return }
        let from = [anchor, start].compactMap { $0 }.first { order.contains($0) } ?? order.first { ids.contains($0) } ?? id
        anchor = from
        let begin = order.firstIndex(of: from) ?? end
        ids = Set(order[min(begin, end)...max(begin, end)])
    }

    public mutating func selectAll(_ order: [UUID]) {
        ids = Set(order)
        anchor = order.first
    }

    public mutating func clear() {
        ids = []
        anchor = nil
    }

    /// The picked items that are in view, in the order shown.
    public func picked(from visible: [ClipItem]) -> [ClipItem] {
        visible.filter { ids.contains($0.id) }
    }

    /// What dragging `item` takes along: all picked items if it is one of them, otherwise just itself.
    public func dragged(with item: ClipItem, from visible: [ClipItem]) -> [ClipItem] {
        guard ids.contains(item.id) else { return [item] }
        let picked = picked(from: visible)
        return picked.contains { $0.id == item.id } ? picked : [item]
    }
}

/// File names for pictures that leave the app, e.g. "Screenshot 2026-12-19 at 19.43.12.png".
public enum ExportName {
    public static func picture(kind: ClipKind, date: Date, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        return (kind == .screenshot ? "Screenshot " : "Image ") + formatter.string(from: date) + ".png"
    }

    /// The name itself, or with " 2", " 3"… when it is taken.
    public static func unique(_ name: String, taken: Set<String>) -> String {
        guard taken.contains(name) else { return name }
        let base = (name as NSString).deletingPathExtension, ext = (name as NSString).pathExtension
        var n = 2
        while taken.contains("\(base) \(n).\(ext)") { n += 1 }
        return "\(base) \(n).\(ext)"
    }
}
