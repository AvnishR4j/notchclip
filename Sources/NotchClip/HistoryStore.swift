import AppKit
import NotchClipCore
import Observation

/// Keeps the clipboard and screenshot history: in memory for the UI, saved as JSON
/// in the app's container, with copied images stored as PNG files beside it.
@MainActor
@Observable
final class HistoryStore {
    private(set) var items: [ClipItem] = []

    @ObservationIgnored let baseURL: URL
    @ObservationIgnored let imagesURL: URL
    @ObservationIgnored private let fileURL: URL
    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private var saveWork: DispatchWorkItem?
    /// Called after an item is added. The flag is false when it was a repeat moved to the top.
    @ObservationIgnored var onItemAdded: ((ClipItem, Bool) -> Void)?

    init(settings: AppSettings, baseURL: URL? = nil) {
        self.settings = settings
        let base = baseURL ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("NotchClip", isDirectory: true)
        self.baseURL = base
        imagesURL = base.appendingPathComponent("Images", isDirectory: true)
        fileURL = base.appendingPathComponent("history.json")
        try? FileManager.default.createDirectory(at: imagesURL, withIntermediateDirectories: true)
    }

    // MARK: Loading and saving

    private struct Archive: Codable {
        var version = 1
        var items: [ClipItem]
    }

    func load() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        do {
            items = try JSONDecoder().decode(Archive.self, from: data).items
            purgeSecrets()
        } catch {
            NSLog("NotchClip: history file unreadable, starting fresh: \(error)")
            let backup = fileURL.deletingPathExtension().appendingPathExtension("broken.json")
            try? FileManager.default.removeItem(at: backup)
            try? FileManager.default.moveItem(at: fileURL, to: backup)
        }
    }

    /// Wipes anything a password app put in history before 1.0.4: from memory, from the
    /// image folder, and from the history file, which is overwritten in place first so the
    /// old text isn't left sitting in the file's previous contents.
    private func purgeSecrets() {
        let (kept, removed) = ClipPrivacy.purge(items)
        guard !removed.isEmpty else { return }
        items = kept
        deleteFiles(of: removed)
        overwriteHistoryFile()
        saveNow()
        NSLog("NotchClip: removed \(removed.count) item(s) copied from a password app")
    }

    private func overwriteHistoryFile() {
        guard let handle = try? FileHandle(forWritingTo: fileURL) else { return }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        guard size > 0 else { return }
        try? handle.seek(toOffset: 0)
        try? handle.write(contentsOf: Data(count: Int(size)))
        try? handle.synchronize()
    }

    private func scheduleSave() {
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.saveNow() }
        }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: work)
    }

    func saveNow() {
        saveWork?.cancel()
        saveWork = nil
        do {
            let data = try JSONEncoder().encode(Archive(items: items))
            try data.write(to: fileURL, options: [.atomic])
        } catch {
            NSLog("NotchClip: could not save history: \(error)")
        }
    }

    // MARK: Queries

    func item(_ id: UUID) -> ClipItem? {
        items.first { $0.id == id }
    }

    func contains(contentKey: String) -> Bool {
        items.contains { $0.contentKey == contentKey }
    }

    func fileURL(for item: ClipItem) -> URL? {
        item.filePath.map { URL(fileURLWithPath: $0) }
    }

    func newImageURL(for id: UUID) -> URL {
        imagesURL.appendingPathComponent("\(id.uuidString).png")
    }

    // MARK: Changes

    func add(_ item: ClipItem) {
        guard !ClipPrivacy.isBlockedSource(item.sourceBundleID) else { return }
        let result = HistoryLogic.insert(item, into: items, limit: settings.historyLimit)
        items = result.items
        deleteFiles(of: result.evicted)
        scheduleSave()
        onItemAdded?(result.items[0], !result.merged)
    }

    /// Moves an item to the top, as when it is copied again from the panel.
    func touch(_ id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        var item = items.remove(at: index)
        item.date = Date()
        items.insert(item, at: 0)
        scheduleSave()
    }

    func togglePin(_ id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].pinned.toggle()
        scheduleSave()
    }

    func remove(_ id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        let removed = items.remove(at: index)
        deleteFiles(of: [removed])
        scheduleSave()
    }

    func setOCRText(_ text: String, for id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].ocrText = text
        scheduleSave()
    }

    /// Removes unpinned items but keeps their files so an undo can bring them back.
    func clearUnpinned() -> [ClipItem] {
        let (kept, removed) = HistoryLogic.clearUnpinned(items)
        items = kept
        scheduleSave()
        return removed
    }

    func restore(_ restored: [ClipItem]) {
        items = HistoryLogic.restore(restored, into: items)
        scheduleSave()
    }

    /// Deletes the files of items that are gone for good.
    func purgeFiles(of removed: [ClipItem]) {
        deleteFiles(of: removed)
    }

    func applyLimit() {
        let (kept, removed) = HistoryLogic.applyLimit(items, limit: settings.historyLimit)
        guard !removed.isEmpty else { return }
        items = kept
        deleteFiles(of: removed)
        scheduleSave()
    }

    func applyAutoClear(now: Date = Date()) {
        let (kept, removed) = HistoryLogic.autoClear(items, policy: settings.autoClear, now: now)
        guard !removed.isEmpty else { return }
        items = kept
        deleteFiles(of: removed)
        scheduleSave()
    }

    private func deleteFiles(of removed: [ClipItem]) {
        let stillUsed = Set(items.compactMap(\.filePath))
        for item in removed where item.ownsFile {
            guard let path = item.filePath, !stillUsed.contains(path) else { continue }
            // Only ever delete inside our own Images folder.
            guard path.hasPrefix(imagesURL.path) else { continue }
            try? FileManager.default.removeItem(atPath: path)
        }
    }
}
