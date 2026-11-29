import AppKit
import Foundation

/// Bounded in-memory cache for finished-item thumbnails (`Thumbnail.jpg`), avoiding
/// synchronous disk reads on every SwiftUI view update or collage drag frame.
@MainActor final class FinishedThumbnailCache {
    static let shared = FinishedThumbnailCache()
    private let cache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 96
        c.totalCostLimit = 16 * 1024 * 1024
        return c
    }()

    func cachedImage(for url: URL) -> NSImage? {
        cache.object(forKey: url.standardizedFileURL.path as NSString)
    }

    func load(url: URL) async -> NSImage? {
        let key = url.standardizedFileURL.path as NSString
        if let hit = cache.object(forKey: key) { return hit }
        let file = url.standardizedFileURL
        let loaded = await Task.detached(priority: .userInitiated) { () -> (NSImage, Int)? in
            guard let data = try? Data(contentsOf: file),
                  let image = NSImage(data: data) else { return nil }
            let pixels = max(1, Int(image.size.width * image.size.height) * 4)
            return (image, pixels)
        }.value
        if let (image, cost) = loaded {
            cache.setObject(image, forKey: key, cost: cost)
            return image
        }
        return nil
    }

    func invalidate(url: URL) {
        cache.removeObject(forKey: url.standardizedFileURL.path as NSString)
    }

    func removeAll() {
        cache.removeAllObjects()
    }
}
