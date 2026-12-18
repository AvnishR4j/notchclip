import AppKit
import NotchClipCore

/// Watches the screenshots folder the user picked and adds new screenshots to history.
@MainActor
final class ScreenshotWatcher {
    private let store: HistoryStore
    private let settings: AppSettings
    private var folderURL: URL?
    private var scoped = false
    private var source: DispatchSourceFileSystemObject?
    private var known = Set<String>()
    private var scanWork: DispatchWorkItem?

    static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "heic", "tiff"]

    init(store: HistoryStore, settings: AppSettings) {
        self.store = store
        self.settings = settings
    }

    var isWatching: Bool { source != nil }

    /// Starts watching the saved folder, if there is one.
    func start() {
        stop()
        guard settings.screenshotDestination == .folder, let url = settings.resolveScreenshotsFolder() else { return }
        watch(url, securityScoped: true)
    }

    /// Watches a folder directly. Used by `start()` and by the self-test.
    func watch(_ url: URL, securityScoped: Bool) {
        stop()
        scoped = securityScoped && url.startAccessingSecurityScopedResource()
        folderURL = url
        // Anything already there is old; only new files count.
        known = Set(imageFiles(in: url).map(\.path))

        let fd = open(url.path, O_EVTONLY)
        guard fd >= 0 else {
            NSLog("NotchClip: cannot watch \(url.path)")
            return
        }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .link], queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.scheduleScan() }
        }
        source.setCancelHandler { close(fd) }
        source.resume()
        self.source = source
    }

    func stop() {
        scanWork?.cancel()
        source?.cancel()
        source = nil
        if scoped { folderURL?.stopAccessingSecurityScopedResource() }
        scoped = false
        folderURL = nil
    }

    /// Asks for the screenshots folder. Returns true if one was chosen.
    @discardableResult
    func chooseFolder() -> Bool {
        NSApp.activate()
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.prompt = "Use This Folder"
        panel.message = "Choose the folder where your screenshots are saved. NotchClip only reads it."
        let current = settings.screenshotsFolderPath.map { URL(fileURLWithPath: $0) }
        panel.directoryURL = current ?? AppSettings.realHomeDirectory.appendingPathComponent("Documents", isDirectory: true)
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        guard settings.setScreenshotsFolder(url) else { return false }
        settings.setScreenshotDestination(.folder)
        start()
        return true
    }

    /// First run: asks whether screenshots go to the clipboard (no folder needed) or a folder.
    func askWhereScreenshotsGo() {
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = "Where do your screenshots go?"
        alert.informativeText = "If your screenshots are copied to the clipboard, NotchClip picks them up from there and needs no folder. If they're saved as files, choose that folder next. You can change this later in Settings."
        alert.addButton(withTitle: "Clipboard")
        alert.addButton(withTitle: "A Folder…")
        if alert.runModal() == .alertSecondButtonReturn, chooseFolder() {
            return
        }
        setDestination(.clipboard)
    }

    func setDestination(_ destination: ScreenshotDestination) {
        settings.setScreenshotDestination(destination)
        if destination == .folder, settings.resolveScreenshotsFolder() == nil {
            if !chooseFolder() { settings.setScreenshotDestination(.clipboard) }
            return
        }
        start()
    }

    // MARK: Scanning

    private func scheduleScan() {
        scanWork?.cancel()
        // Screenshots are written to a hidden file and then renamed; give that a moment.
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.scan() }
        }
        scanWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    private func scan() {
        guard let folderURL else { return }
        let files = imageFiles(in: folderURL)
        let fresh = files.filter { !known.contains($0.path) }
        known = Set(files.map(\.path))
        let sorted = fresh.sorted { creationDate($0) < creationDate($1) }
        for url in sorted where Self.isScreenshot(url) {
            store.add(ClipItem(kind: .screenshot, date: Date(), sourceAppName: "Screenshot",
                               sourceBundleID: "com.apple.screenshot.launcher",
                               filePath: url.path, contentKey: "s:" + url.path))
        }
    }

    private func imageFiles(in folder: URL) -> [URL] {
        let contents = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey], options: [.skipsHiddenFiles])) ?? []
        return contents.filter { Self.imageExtensions.contains($0.pathExtension.lowercased()) }
    }

    private func creationDate(_ url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
    }

    /// By name, or by the marker macOS adds to screenshot files.
    static func isScreenshot(_ url: URL) -> Bool {
        if HistoryLogic.looksLikeScreenshotName(url.lastPathComponent) { return true }
        return getxattr(url.path, "com.apple.metadata:kMDItemIsScreenCapture", nil, 0, 0, 0) > 0
    }
}
