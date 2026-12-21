import AppKit
import NotchClipCore
import Observation

/// Holds the user's preferences, saved in UserDefaults.
@MainActor
@Observable
final class AppSettings {
    static let shared = AppSettings()

    @ObservationIgnored private let defaults: UserDefaults

    private(set) var historyLimit: Int
    private(set) var autoClear: AutoClearPolicy
    private(set) var screenshotsFolderPath: String?
    private(set) var screenshotDestination: ScreenshotDestination

    static let historyLimitChoices = [100, 250, 500, 1000, 2000]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let limit = defaults.integer(forKey: Keys.historyLimit)
        historyLimit = limit > 0 ? limit : 500
        autoClear = AutoClearPolicy(rawValue: defaults.string(forKey: Keys.autoClear) ?? "") ?? .off
        let folderPath = defaults.string(forKey: Keys.screenshotsPath)
        screenshotsFolderPath = folderPath
        // Anyone who skipped or never saw the folder question gets Clipboard.
        screenshotDestination = ScreenshotDestination(rawValue: defaults.string(forKey: Keys.screenshotDestination) ?? "")
            ?? (folderPath == nil ? .clipboard : .folder)
    }

    func setScreenshotDestination(_ value: ScreenshotDestination) {
        screenshotDestination = value
        defaults.set(value.rawValue, forKey: Keys.screenshotDestination)
    }

    func setHistoryLimit(_ value: Int) {
        historyLimit = max(10, value)
        defaults.set(historyLimit, forKey: Keys.historyLimit)
    }

    func setAutoClear(_ value: AutoClearPolicy) {
        autoClear = value
        defaults.set(value.rawValue, forKey: Keys.autoClear)
    }

    var screenshotsPromptShown: Bool {
        get { defaults.bool(forKey: Keys.screenshotsPrompt) }
        set { defaults.set(newValue, forKey: Keys.screenshotsPrompt) }
    }

    /// Nil until the user turns Open at Login on or off.
    var openAtLogin: Bool? {
        get { defaults.object(forKey: Keys.openAtLogin) as? Bool }
        set { defaults.set(newValue, forKey: Keys.openAtLogin) }
    }

    var loginApprovalAsked: Bool {
        get { defaults.bool(forKey: Keys.loginApprovalAsked) }
        set { defaults.set(newValue, forKey: Keys.loginApprovalAsked) }
    }

    var pasteInfoShown: Bool {
        get { defaults.bool(forKey: Keys.pasteInfo) }
        set { defaults.set(newValue, forKey: Keys.pasteInfo) }
    }

    /// Remembers the folder with a security-scoped bookmark so the sandbox keeps access.
    func setScreenshotsFolder(_ url: URL) -> Bool {
        do {
            let data = try url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
            defaults.set(data, forKey: Keys.screenshotsBookmark)
            defaults.set(url.path, forKey: Keys.screenshotsPath)
            screenshotsFolderPath = url.path
            return true
        } catch {
            NSLog("NotchClip: could not bookmark \(url.path): \(error)")
            return false
        }
    }

    func clearScreenshotsFolder() {
        defaults.removeObject(forKey: Keys.screenshotsBookmark)
        defaults.removeObject(forKey: Keys.screenshotsPath)
        screenshotsFolderPath = nil
    }

    func resolveScreenshotsFolder() -> URL? {
        guard let data = defaults.data(forKey: Keys.screenshotsBookmark) else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: .withSecurityScope, relativeTo: nil, bookmarkDataIsStale: &stale) else {
            return nil
        }
        if stale {
            // Refresh the bookmark while we still have access.
            if url.startAccessingSecurityScopedResource() {
                _ = setScreenshotsFolder(url)
                url.stopAccessingSecurityScopedResource()
            }
        }
        return url
    }

    /// The real home folder (inside the sandbox, NSHomeDirectory points at the container).
    static var realHomeDirectory: URL {
        if let pw = getpwuid(getuid()), let dir = pw.pointee.pw_dir {
            return URL(fileURLWithPath: String(cString: dir), isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
    }

    private enum Keys {
        static let historyLimit = "historyLimit"
        static let autoClear = "autoClear"
        static let screenshotsBookmark = "screenshotsBookmark"
        static let screenshotsPath = "screenshotsPath"
        static let screenshotsPrompt = "screenshotsPromptShown"
        static let pasteInfo = "pasteInfoShown"
        static let openAtLogin = "openAtLogin"
        static let loginApprovalAsked = "loginApprovalAsked"
        static let screenshotDestination = "screenshotDestination"
    }
}
