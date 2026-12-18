import AppKit
import ImageIO

/// Small thumbnails for image cards, made with ImageIO and kept only while the panel is open.
@MainActor
final class ThumbnailCache {
    static let shared = ThumbnailCache()
    private var images: [String: NSImage] = [:]

    func cached(_ path: String) -> NSImage? { images[path] }

    func thumbnail(for path: String) async -> NSImage? {
        if let image = images[path] { return image }
        let box = await Task.detached(priority: .userInitiated) { Self.makeThumbnail(path: path) }.value
        guard let cgImage = box?.image else { return nil }
        let image = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width / 2, height: cgImage.height / 2))
        images[path] = image
        return image
    }

    func removeAll() {
        images.removeAll()
    }

    private struct Box: @unchecked Sendable { let image: CGImage }

    nonisolated private static func makeThumbnail(path: String) -> Box? {
        let url = URL(fileURLWithPath: path) as CFURL
        guard let source = CGImageSourceCreateWithURL(url, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: 600, // about 300 pt on a Retina screen
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return Box(image: image)
    }
}
