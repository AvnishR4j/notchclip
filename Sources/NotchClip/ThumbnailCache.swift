import AppKit
import ImageIO

/// Card-sized thumbnails, made with ImageIO off the main thread when items arrive, and kept
/// (most recent few dozen) so opening the panel never waits on decoding.
@MainActor
final class ThumbnailCache {
    static let shared = ThumbnailCache()
    /// About 40 card thumbnails at roughly 0.3 MB each.
    static let capacity = 40

    private var images: [String: NSImage] = [:]
    /// Paths in order of last use, most recent last.
    private var order: [String] = []
    private var inFlight: [String: Task<NSImage?, Never>] = [:]

    func cached(_ path: String) -> NSImage? { images[path] }

    func thumbnail(for path: String) async -> NSImage? {
        if let image = images[path] {
            touch(path)
            return image
        }
        if let task = inFlight[path] { return await task.value }
        let task = Task<NSImage?, Never> {
            let box = await Task.detached(priority: .userInitiated) { Self.makeThumbnail(path: path) }.value
            guard let cgImage = box?.image else { return nil }
            return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width / 2, height: cgImage.height / 2))
        }
        inFlight[path] = task
        let image = await task.value
        inFlight[path] = nil
        if let image { store(image, for: path) }
        return image
    }

    /// Decodes thumbnails in the background for the newest items (first in the list).
    func prewarm(_ paths: [String]) {
        for path in paths.prefix(Self.capacity) where images[path] == nil && inFlight[path] == nil {
            Task { _ = await thumbnail(for: path) }
        }
    }

    /// Supplies a ready-made image; the demo renderer uses it for close-ups sharper than a card needs.
    func preload(_ image: NSImage, for path: String) { store(image, for: path) }

    func removeAll() {
        images.removeAll()
        order.removeAll()
    }

    /// Called once the panel has closed. Thumbnails are kept for next time; the cache is bounded.
    func panelClosed() {}

    private func store(_ image: NSImage, for path: String) {
        images[path] = image
        touch(path)
        while order.count > Self.capacity {
            images[order.removeFirst()] = nil
        }
    }

    private func touch(_ path: String) {
        if let index = order.firstIndex(of: path) { order.remove(at: index) }
        order.append(path)
    }

    private struct Box: @unchecked Sendable { let image: CGImage }

    /// Just big enough to fill a card on a Retina screen (2x), whatever the picture's shape.
    nonisolated private static func makeThumbnail(path: String) -> Box? {
        let url = URL(fileURLWithPath: path) as CFURL
        guard let source = CGImageSourceCreateWithURL(url, nil) else { return nil }
        let card = CGSize(width: 112, height: 104) // NotchModel.cardSize
        var maxPixel: CGFloat = 360
        if let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let w = props[kCGImagePropertyPixelWidth] as? CGFloat, let h = props[kCGImagePropertyPixelHeight] as? CGFloat,
           w > 0, h > 0 {
            let fill = max(card.width / w, card.height / h) // points per pixel to fill the card
            maxPixel = min(max(w, h), (2 * fill * max(w, h)).rounded(.up))
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return Box(image: image)
    }
}
