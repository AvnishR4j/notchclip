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
    var dragProvider: (ClipItem) -> NSItemProvider

    /// Lets a card be dragged into other apps.
    static func itemProvider(for item: ClipItem) -> NSItemProvider {
        switch item.kind {
        case .text:
            return NSItemProvider(object: (item.text ?? "") as NSString)
        case .link:
            if let text = item.text, let url = URL(string: text) {
                return NSItemProvider(object: url as NSURL)
            }
            return NSItemProvider(object: (item.text ?? "") as NSString)
        case .image, .screenshot, .file:
            if let path = item.filePath, let provider = NSItemProvider(contentsOf: URL(fileURLWithPath: path)) {
                return provider
            }
            return NSItemProvider()
        }
    }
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

    static func string(for date: Date, now: Date = Date()) -> String {
        if now.timeIntervalSince(date) < 45 { return "now" }
        return formatter.localizedString(for: date, relativeTo: now)
    }
}
