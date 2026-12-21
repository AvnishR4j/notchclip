import Foundation

/// The rules for keeping history in order. Pure functions over arrays, newest first.
public enum HistoryLogic {
    public struct InsertResult: Sendable {
        public var items: [ClipItem]
        /// Items pushed out by the history limit.
        public var evicted: [ClipItem]
        /// True when the content was already in history and was moved to the top.
        public var merged: Bool
    }

    /// Adds an item at the top. If the same content is already there it moves to the top
    /// instead (keeping its pin, file and recognised text). Then applies the limit.
    public static func insert(_ item: ClipItem, into items: [ClipItem], limit: Int) -> InsertResult {
        var list = items
        var merged = false
        var newItem = item
        if let index = list.firstIndex(where: { $0.contentKey == item.contentKey }) {
            var existing = list.remove(at: index)
            existing.date = item.date
            existing.sourceAppName = item.sourceAppName ?? existing.sourceAppName
            existing.sourceBundleID = item.sourceBundleID ?? existing.sourceBundleID
            newItem = existing
            merged = true
        }
        list.insert(newItem, at: 0)
        let trimmed = applyLimit(list, limit: limit)
        return InsertResult(items: trimmed.kept, evicted: trimmed.removed, merged: merged)
    }

    /// Keeps the newest `limit` unpinned items. Pinned items are always kept and don't count.
    public static func applyLimit(_ items: [ClipItem], limit: Int) -> (kept: [ClipItem], removed: [ClipItem]) {
        var kept: [ClipItem] = []
        var removed: [ClipItem] = []
        var unpinnedCount = 0
        for item in items {
            if item.pinned {
                kept.append(item)
            } else if unpinnedCount < max(limit, 0) {
                kept.append(item)
                unpinnedCount += 1
            } else {
                removed.append(item)
            }
        }
        return (kept, removed)
    }

    /// Removes unpinned items older than the policy allows.
    public static func autoClear(_ items: [ClipItem], policy: AutoClearPolicy, now: Date) -> (kept: [ClipItem], removed: [ClipItem]) {
        guard let maxAge = policy.maxAge else { return (items, []) }
        let cutoff = now.addingTimeInterval(-maxAge)
        var kept: [ClipItem] = []
        var removed: [ClipItem] = []
        for item in items {
            if item.pinned || item.date >= cutoff { kept.append(item) } else { removed.append(item) }
        }
        return (kept, removed)
    }

    /// Removes every unpinned item.
    public static func clearUnpinned(_ items: [ClipItem]) -> (kept: [ClipItem], removed: [ClipItem]) {
        (items.filter(\.pinned), items.filter { !$0.pinned })
    }

    /// Puts items back after an undo, newest first, without duplicating anything still there.
    public static func restore(_ restored: [ClipItem], into items: [ClipItem]) -> [ClipItem] {
        let present = Set(items.map(\.id))
        let merged = items + restored.filter { !present.contains($0.id) }
        return merged.sorted { $0.date > $1.date }
    }

    /// True when the item passes the filter chip and the search text.
    public static func matches(_ item: ClipItem, query: String, filter: ClipFilter) -> Bool {
        guard filter.accepts(item.kind) else { return false }
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return true }
        // Masked text is never searchable, so typing can't probe what it says.
        let fields = [item.isSensitive ? nil : item.text, item.ocrText, item.fileName, item.linkHost, item.sourceAppName]
        return fields.contains { field in
            guard let field else { return false }
            return field.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
    }

    /// True for a single-line http(s) address, or one starting with www.
    public static func isWebURL(_ string: String) -> Bool {
        let s = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty, s.count < 4096, !s.contains(where: { $0.isWhitespace }) else { return false }
        if s.lowercased().hasPrefix("www."), s.contains(".") { return true }
        guard let url = URL(string: s), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host(), !host.isEmpty else { return false }
        return true
    }

    /// File names macOS and common tools give to screenshots.
    public static func looksLikeScreenshotName(_ name: String) -> Bool {
        let lower = name.lowercased()
        guard !lower.hasPrefix(".") else { return false }
        let ext = (lower as NSString).pathExtension
        guard ["png", "jpg", "jpeg", "heic", "tiff"].contains(ext) else { return false }
        return lower.hasPrefix("screenshot") || lower.hasPrefix("screen shot") || lower.hasPrefix("cleanshot")
    }
}
