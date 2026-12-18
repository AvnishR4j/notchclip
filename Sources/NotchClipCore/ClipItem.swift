import Foundation

/// The kind of thing a history entry holds.
public enum ClipKind: String, Codable, Sendable, CaseIterable {
    case text, link, image, screenshot, file

    public var symbolName: String {
        switch self {
        case .text: "text.alignleft"
        case .link: "link"
        case .image: "photo"
        case .screenshot: "camera.viewfinder"
        case .file: "doc"
        }
    }
}

/// One entry in the clipboard and screenshot history.
public struct ClipItem: Codable, Identifiable, Sendable, Equatable {
    public var id: UUID
    public var kind: ClipKind
    public var date: Date
    public var sourceAppName: String?
    public var sourceBundleID: String?
    /// Plain text, or the URL string for links.
    public var text: String?
    /// Image, screenshot or file location on disk.
    public var filePath: String?
    /// Text found in an image or screenshot. Empty once recognition ran and found nothing.
    public var ocrText: String?
    public var pinned: Bool
    public var isSensitive: Bool
    /// Identifies identical content so repeats move to the top instead of piling up.
    public var contentKey: String
    /// True when the file lives in the app's own storage and should be deleted with the item.
    public var ownsFile: Bool

    public init(
        id: UUID = UUID(),
        kind: ClipKind,
        date: Date = Date(),
        sourceAppName: String? = nil,
        sourceBundleID: String? = nil,
        text: String? = nil,
        filePath: String? = nil,
        ocrText: String? = nil,
        pinned: Bool = false,
        isSensitive: Bool = false,
        contentKey: String,
        ownsFile: Bool = false
    ) {
        self.id = id
        self.kind = kind
        self.date = date
        self.sourceAppName = sourceAppName
        self.sourceBundleID = sourceBundleID
        self.text = text
        self.filePath = filePath
        self.ocrText = ocrText
        self.pinned = pinned
        self.isSensitive = isSensitive
        self.contentKey = contentKey
        self.ownsFile = ownsFile
    }

    public var fileName: String? {
        filePath.map { ($0 as NSString).lastPathComponent }
    }

    public var linkHost: String? {
        guard kind == .link, let text, let url = URL(string: text) else { return nil }
        return url.host()?.replacingOccurrences(of: "www.", with: "", options: .anchored)
    }

    public var needsOCR: Bool {
        (kind == .image || kind == .screenshot) && ocrText == nil
    }
}

/// The filter chips in the panel.
public enum ClipFilter: String, CaseIterable, Sendable, Identifiable {
    case all, text, links, images, screenshots, files

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .all: "All"
        case .text: "Text"
        case .links: "Links"
        case .images: "Images"
        case .screenshots: "Screenshots"
        case .files: "Files"
        }
    }

    /// The filter after tapping `tapped` in the filter row: it switches to that filter,
    /// and tapping the one already chosen goes back to All.
    public func tapping(_ tapped: ClipFilter) -> ClipFilter {
        tapped == self ? .all : tapped
    }

    public func accepts(_ kind: ClipKind) -> Bool {
        switch self {
        case .all: true
        case .text: kind == .text
        case .links: kind == .link
        case .images: kind == .image
        case .screenshots: kind == .screenshot
        case .files: kind == .file
        }
    }
}

/// How long unpinned items are kept.
public enum AutoClearPolicy: String, CaseIterable, Codable, Sendable, Identifiable {
    case off, oneDay, sevenDays

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .off: "Never"
        case .oneDay: "After 1 day"
        case .sevenDays: "After 7 days"
        }
    }

    public var maxAge: TimeInterval? {
        switch self {
        case .off: nil
        case .oneDay: 24 * 60 * 60
        case .sevenDays: 7 * 24 * 60 * 60
        }
    }
}
