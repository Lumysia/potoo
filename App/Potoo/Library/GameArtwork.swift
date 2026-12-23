import ImageIO
import SwiftUI

/// A game's decoded picture, shared by every view that shows the same file, so a cover is on
/// screen at once when its page opens and never decoded twice.
@MainActor
struct GameArtwork {
    private static let images: NSCache<NSURL, CGImage> = {
        let cache = NSCache<NSURL, CGImage>()
        cache.totalCostLimit = 48 * 1024 * 1024
        return cache
    }()
    private static var loading: [URL: Task<CGImage?, Never>] = [:]
    private var file: URL?
    private var decoded: CGImage?

    func image(for url: URL?) -> CGImage? {
        guard let url else { return nil }
        return file == url ? decoded : Self.images.object(forKey: url as NSURL)
    }

    func isMissing(_ url: URL?) -> Bool {
        url == nil || (file == url && decoded == nil)
    }

    static func read(_ url: URL?) async -> GameArtwork {
        guard let url else { return GameArtwork() }
        if let image = images.object(forKey: url as NSURL) {
            return GameArtwork(file: url, decoded: image)
        }
        if let task = loading[url] {
            return GameArtwork(file: url, decoded: await task.value)
        }
        let task = Task { await decode(url) }
        loading[url] = task
        let image = await task.value
        loading[url] = nil
        if let image {
            images.setObject(image, forKey: url as NSURL, cost: image.bytesPerRow * image.height)
        }
        return GameArtwork(file: url, decoded: image)
    }

    @concurrent
    private nonisolated static func decode(_ file: URL) async -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
    }
}

extension View {
    func gameArtwork(_ file: URL?, into state: Binding<GameArtwork>) -> some View {
        task(id: file) {
            let artwork = await GameArtwork.read(file)
            guard !Task.isCancelled else { return }
            state.wrappedValue = artwork
        }
    }
}
