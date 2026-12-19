import AppKit
import NotchClipCore

/// Turns history items into what other apps receive from a drag or a copy of several items:
/// one file per picture or file, and the texts joined into one.
@MainActor
enum ClipExport {
    private static var folder: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("Exports", isDirectory: true)
    }

    static func writers(for items: [ClipItem]) -> [NSPasteboardWriting] {
        var writers: [NSPasteboardWriting] = fileURLs(for: items).map { url, isPicture -> NSPasteboardWriting in
            if isPicture { return PictureWriter(url: url) }
            return url as NSURL
        }
        let texts = items.filter { $0.kind == .text || $0.kind == .link }
        if texts.count == 1, writers.isEmpty, texts[0].kind == .link, let url = texts[0].text.flatMap(URL.init(string:)) {
            writers.append(url as NSURL)
        } else if !texts.isEmpty {
            writers.append(texts.compactMap(\.text).joined(separator: "\n") as NSString)
        }
        return writers
    }

    /// Pictures from the clipboard are stored under internal names, so they go out as copies with
    /// readable ones. On APFS such a copy takes no extra space.
    private static func fileURLs(for items: [ClipItem]) -> [(URL, isPicture: Bool)] {
        let fm = FileManager.default
        var batch: URL?
        var taken: Set<String> = []
        return items.compactMap { item in
            guard let path = item.filePath, item.kind != .text, item.kind != .link else { return nil }
            let original = URL(fileURLWithPath: path)
            guard item.ownsFile else { return (original, item.kind != .file) }
            let directory = batch ?? folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
            if batch == nil {
                try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
                batch = directory
            }
            let name = ExportName.unique(ExportName.picture(kind: item.kind, date: item.date), taken: taken)
            let copy = directory.appendingPathComponent(name)
            do { try fm.copyItem(at: original, to: copy) } catch { return nil }
            taken.insert(name)
            return (copy, true)
        }
    }

    /// Removes the copies made since `start`.
    static func cleanUp(newerThan start: Date) {
        cleanUp { $0 >= start }
    }

    /// Removes the copies of earlier drags. They stay a while because apps may read them late.
    static func cleanUp(olderThan age: TimeInterval) {
        cleanUp { Date().timeIntervalSince($0) >= age }
    }

    private static func cleanUp(where matches: (Date) -> Bool) {
        let fm = FileManager.default
        for url in (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey])) ?? [] {
            let created = (try? url.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? .distantPast
            if matches(created) { try? fm.removeItem(at: url) }
        }
    }
}

/// A picture as a file, and as image data for apps that only take that.
private final class PictureWriter: NSObject, NSPasteboardWriting {
    private let url: NSURL
    init(url: URL) { self.url = url as NSURL }

    private var isPNG: Bool { url.pathExtension?.lowercased() == "png" }

    func writableTypes(for pasteboard: NSPasteboard) -> [NSPasteboard.PasteboardType] {
        url.writableTypes(for: pasteboard) + (isPNG ? [.png] : [])
    }

    func writingOptions(forType type: NSPasteboard.PasteboardType, pasteboard: NSPasteboard) -> NSPasteboard.WritingOptions {
        type == .png ? .promised : url.writingOptions(forType: type, pasteboard: pasteboard)
    }

    func pasteboardPropertyList(forType type: NSPasteboard.PasteboardType) -> Any? {
        type == .png ? try? Data(contentsOf: url as URL) : url.pasteboardPropertyList(forType: type)
    }
}
