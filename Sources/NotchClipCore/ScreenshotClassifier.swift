import Foundation

/// Decides whether an image that arrived on the clipboard came from the macOS screenshot tool
/// (⇧⌘3, ⇧⌘4, ⇧⌘5 or ⇧⌃⌘3/4 with screenshots set to go to the clipboard).
public enum ScreenshotClassifier {
    /// Bundle identifiers of the system screenshot tool.
    public static let screenshotBundleIDs: Set<String> = [
        "com.apple.screencaptureui",
        "com.apple.screenshot.launcher",
        "com.apple.screencapture",
    ]

    /// How long after the screenshot tool was last seen a clipboard image still counts as its capture.
    public static let activityWindow: TimeInterval = 10

    /// - Parameters:
    ///   - exifUserComment: The image's EXIF user comment. macOS writes "Screenshot" into the images it captures.
    ///   - frontmostBundleID: The app in front when the clipboard changed.
    ///   - lastScreenshotToolActivity: When the screenshot tool was last seen running.
    public static func isScreenshot(
        exifUserComment: String?,
        frontmostBundleID: String?,
        lastScreenshotToolActivity: Date?,
        now: Date = Date()
    ) -> Bool {
        if let comment = exifUserComment?.trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters)),
           comment.caseInsensitiveCompare("Screenshot") == .orderedSame {
            return true
        }
        if let frontmostBundleID, screenshotBundleIDs.contains(frontmostBundleID) {
            return true
        }
        if let last = lastScreenshotToolActivity, now.timeIntervalSince(last) >= 0, now.timeIntervalSince(last) <= activityWindow {
            return true
        }
        return false
    }
}

/// Where the user's screenshots end up.
public enum ScreenshotDestination: String, CaseIterable, Codable, Sendable, Identifiable {
    case clipboard, folder

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .clipboard: "Clipboard"
        case .folder: "A folder"
        }
    }
}
