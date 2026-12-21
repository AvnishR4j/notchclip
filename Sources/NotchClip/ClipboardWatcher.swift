import AppKit
import CryptoKit
import ImageIO
import NotchClipCore

/// Watches the general pasteboard for new copied items and copies history items back.
@MainActor
final class ClipboardWatcher {
    private let store: HistoryStore
    private let pasteboard: NSPasteboard
    private var timer: Timer?
    private var lastChangeCount: Int
    private var ownChangeCount = -1
    /// When the system screenshot tool was last seen running.
    private var lastScreenshotToolActivity: Date?
    private var workspaceObservers: [NSObjectProtocol] = []

    static let maxImageBytes = 60 * 1024 * 1024
    static let maxTextLength = 200_000

    init(store: HistoryStore, pasteboard: NSPasteboard = .general) {
        self.store = store
        self.pasteboard = pasteboard
        lastChangeCount = pasteboard.changeCount
        watchScreenshotTool()
    }

    /// Notes when the screenshot tool starts or quits, as one sign that a clipboard image is a screenshot.
    private func watchScreenshotTool() {
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification, NSWorkspace.didActivateApplicationNotification] {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let bundleID = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
                MainActor.assumeIsolated {
                    if let bundleID, ScreenshotClassifier.screenshotBundleIDs.contains(bundleID) {
                        self?.lastScreenshotToolActivity = Date()
                    }
                }
            }
            workspaceObservers.append(token)
        }
    }

    private func screenshotToolRunningNow() -> Bool {
        NSWorkspace.shared.runningApplications.contains { app in
            app.bundleIdentifier.map { ScreenshotClassifier.screenshotBundleIDs.contains($0) } ?? false
        }
    }

    /// The EXIF user comment macOS writes ("Screenshot") into the images it captures.
    static func exifUserComment(of data: Data) -> String? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] else { return nil }
        return exif[kCGImagePropertyExifUserComment] as? String
    }

    func start() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        timer.tolerance = 0.25
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    var accessBehavior: NSPasteboard.AccessBehavior {
        pasteboard.accessBehavior
    }

    /// Checking the change count never triggers the system's paste prompt; reading does.
    func poll() {
        let count = pasteboard.changeCount
        guard count != lastChangeCount else { return }
        lastChangeCount = count
        guard count != ownChangeCount else { return }
        guard pasteboard.accessBehavior != .alwaysDeny else { return }
        capture()
    }

    // MARK: Reading

    func capture() {
        let typeList = (pasteboard.types ?? []).map(\.rawValue)
        guard !typeList.isEmpty else { return }
        let types = Set(typeList)
        let app = NSWorkspace.shared.frontmostApplication
        // Secrets are dropped before anything is read: no text, no image, no recognition.
        guard !ClipPrivacy.shouldSkip(types: typeList, sourceBundleID: app?.bundleIdentifier) else { return }
        let isSelf = app?.processIdentifier == ProcessInfo.processInfo.processIdentifier
        let appName = isSelf ? nil : app?.localizedName
        let bundleID = isSelf ? nil : app?.bundleIdentifier
        if screenshotToolRunningNow() { lastScreenshotToolActivity = Date() }

        // Files copied in Finder and elsewhere.
        if types.contains(NSPasteboard.PasteboardType.fileURL.rawValue),
           let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !urls.isEmpty {
            for url in urls.prefix(20).reversed() {
                store.add(ClipItem(kind: .file, sourceAppName: appName, sourceBundleID: bundleID,
                                   filePath: url.path, contentKey: "f:" + url.path))
            }
            return
        }

        // Prefer an image when the source lists it before any text.
        let imageIndex = typeList.firstIndex { $0 == NSPasteboard.PasteboardType.png.rawValue || $0 == NSPasteboard.PasteboardType.tiff.rawValue }
        let textIndex = typeList.firstIndex { $0 == NSPasteboard.PasteboardType.string.rawValue }
        if let imageIndex, textIndex == nil || imageIndex < textIndex! {
            if captureImage(appName: appName, bundleID: bundleID) { return }
        }

        if let string = pasteboard.string(forType: .string) {
            let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            if HistoryLogic.isWebURL(trimmed) {
                let link = trimmed.lowercased().hasPrefix("www.") ? "https://" + trimmed : trimmed
                store.add(ClipItem(kind: .link, sourceAppName: appName, sourceBundleID: bundleID,
                                   text: link, contentKey: "l:" + link))
            } else {
                let text = String(string.prefix(Self.maxTextLength))
                store.add(ClipItem(kind: .text, sourceAppName: appName, sourceBundleID: bundleID,
                                   text: text, isSensitive: SensitiveDetector.isSensitive(text),
                                   contentKey: "t:" + Self.hash(Data(text.utf8))))
            }
            return
        }

        if types.contains(NSPasteboard.PasteboardType.URL.rawValue),
           let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: nil) as? [URL],
           let url = urls.first, !url.isFileURL {
            store.add(ClipItem(kind: .link, sourceAppName: appName, sourceBundleID: bundleID,
                               text: url.absoluteString, contentKey: "l:" + url.absoluteString))
            return
        }

        if imageIndex != nil {
            _ = captureImage(appName: appName, bundleID: bundleID)
        }
    }

    private func captureImage(appName: String?, bundleID: String?) -> Bool {
        guard let raw = pasteboard.data(forType: .png) ?? pasteboard.data(forType: .tiff),
              raw.count <= Self.maxImageBytes else { return false }
        let png: Data
        if raw.starts(with: [0x89, 0x50, 0x4E, 0x47]) {
            png = raw
        } else if let rep = NSBitmapImageRep(data: raw), let converted = rep.representation(using: .png, properties: [:]) {
            png = converted
        } else {
            return false
        }
        let screenshot = ScreenshotClassifier.isScreenshot(
            exifUserComment: Self.exifUserComment(of: raw),
            frontmostBundleID: bundleID,
            lastScreenshotToolActivity: lastScreenshotToolActivity
        )
        let key = "i:" + Self.hash(png)
        let id = UUID()
        var path: String?
        if !store.contains(contentKey: key) {
            let url = store.newImageURL(for: id)
            do {
                try png.write(to: url, options: .atomic)
                path = url.path
            } catch {
                NSLog("NotchClip: could not save image: \(error)")
                return false
            }
        }
        if screenshot {
            store.add(ClipItem(id: id, kind: .screenshot, sourceAppName: "Screenshot",
                               sourceBundleID: "com.apple.screenshot.launcher",
                               filePath: path, contentKey: key, ownsFile: true))
        } else {
            store.add(ClipItem(id: id, kind: .image, sourceAppName: appName, sourceBundleID: bundleID,
                               filePath: path, contentKey: key, ownsFile: true))
        }
        return true
    }

    static func hash(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: Writing

    /// Puts several items on the pasteboard together: one file per picture or file, texts joined by line.
    func copyToPasteboard(_ items: [ClipItem]) -> Bool {
        if items.count == 1 { return copyToPasteboard(items[0]) }
        let writers = ClipExport.writers(for: items)
        guard !writers.isEmpty else { return false }
        pasteboard.clearContents()
        let ok = pasteboard.writeObjects(writers)
        ownChangeCount = pasteboard.changeCount
        lastChangeCount = ownChangeCount
        if ok { items.reversed().forEach { store.touch($0.id) } }
        return ok
    }

    /// Puts an item back on the pasteboard, without recording it again as a new copy.
    @discardableResult
    func copyToPasteboard(_ item: ClipItem) -> Bool {
        pasteboard.clearContents()
        var ok = false
        switch item.kind {
        case .text:
            ok = pasteboard.setString(item.text ?? "", forType: .string)
        case .link:
            if let text = item.text {
                if let url = URL(string: text) {
                    pasteboard.writeObjects([url as NSURL])
                }
                ok = pasteboard.setString(text, forType: .string)
            }
        case .image, .screenshot:
            if let path = item.filePath, let data = try? Data(contentsOf: URL(fileURLWithPath: path)) {
                if data.starts(with: [0x89, 0x50, 0x4E, 0x47]) {
                    ok = pasteboard.setData(data, forType: .png)
                } else if let image = NSImage(data: data) {
                    ok = pasteboard.writeObjects([image])
                }
            }
        case .file:
            if let path = item.filePath {
                ok = pasteboard.writeObjects([URL(fileURLWithPath: path) as NSURL])
            }
        }
        ownChangeCount = pasteboard.changeCount
        lastChangeCount = ownChangeCount
        if ok { store.touch(item.id) }
        return ok
    }
}
