import AppKit
import NotchClipCore

/// What the panel's buttons and cards do, provided by the app delegate.
struct PanelActions {
    var copy: (ClipItem) -> Void
    var togglePin: (ClipItem) -> Void
    var delete: (ClipItem) -> Void
    var reveal: (ClipItem) -> Void
    var clearAll: () -> Void
    var undoClear: () -> Void
    /// A click on a card, with the modifier keys held.
    var click: (ClipItem, NSEvent.ModifierFlags) -> Void = { _, _ in }
    /// The items that travel when this card is dragged.
    var dragged: (ClipItem) -> [ClipItem] = { [$0] }
    var dragBegan: () -> Void = {}
    /// True when another app took the items.
    var dragEnded: (Bool) -> Void = { _ in }
}

/// App and file icons, looked up once.
@MainActor
enum IconCache {
    private static var apps: [String: NSImage] = [:]
    private static var files: [String: NSImage] = [:]

    static func app(_ bundleID: String?) -> NSImage? {
        guard let bundleID else { return nil }
        if let icon = apps[bundleID] { return icon }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        apps[bundleID] = icon
        return icon
    }

    static func file(_ path: String) -> NSImage {
        if let icon = files[path] { return icon }
        let icon = NSWorkspace.shared.icon(forFile: path)
        files[path] = icon
        return icon
    }
}

@MainActor
enum RelativeTime {
    private static let formatter: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .abbreviated
        return f
    }()

    /// Set only while drawing the demo.
    static var frozen: Date?

    static func string(for date: Date, now: Date? = nil) -> String {
        let now = now ?? frozen ?? Date()
        if now.timeIntervalSince(date) < 45 { return "now" }
        return formatter.localizedString(for: date, relativeTo: now)
    }
}
