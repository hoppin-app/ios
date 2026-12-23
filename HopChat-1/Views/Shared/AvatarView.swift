//
//  AvatarView.swift
//  HopChat-1
//
//  Shared avatar + presence components. Other feature views (people, settings,
//  chat) all render identities through these two types, so a change to how a
//  contact looks happens in exactly one place.
//
//  Dynamic Type note: the circle itself is a fixed geometric size (an avatar is
//  an image, not text), but the initials inside scale with the user's text size
//  through `.font(.headline)` + `minimumScaleFactor`, so they never clip.
//

import SwiftUI
import ImageIO
import UIKit

// MARK: - Avatar

struct AvatarView: View {

    private let name: String
    private let imageURL: URL?
    private let size: CGFloat

    init(name: String, imageURL: URL?, size: CGFloat = 52) {
        self.name = name
        self.imageURL = imageURL
        self.size = size
    }

    var body: some View {
        ZStack {
            // Quiet, like the rest of the page: grey initials on a light wash
            // of the ink.
            Circle()
                .fill(Palette.canvas)
                .overlay(Circle().fill(Palette.ink.opacity(0.08)))

            if let imageURL {
                CachedFileImage(url: imageURL, maxPixel: size * 3)
                    .clipShape(Circle())
            } else {
                Text(AvatarView.initials(for: name))
                    .font(.headline)
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
                    .foregroundStyle(Palette.muted)
                    .padding(size * 0.18)
            }
        }
        .frame(width: size, height: size)
        // The avatar is decoration; the surrounding row supplies the real label.
        .accessibilityHidden(true)
    }

    // MARK: Derivations

    /// Up to two initials, falling back to the first character.
    nonisolated static func initials(for name: String) -> String {
        let words = name
            .split(whereSeparator: { $0 == " " || $0 == "-" })
            .filter { $0.first?.isLetter == true }
            .prefix(2)
        let letters = words.compactMap { $0.first }.map { String($0).uppercased() }.joined()
        if !letters.isEmpty { return letters }
        let first = name.trimmingCharacters(in: .whitespaces).first.map { String($0).uppercased() }
        return first ?? "#"
    }
}

// MARK: - Presence

struct PresenceDot: View {

    private let status: PresenceStatus

    init(status: PresenceStatus) {
        self.status = status
    }

    var body: some View {
        Circle()
            .fill(fill)
            .frame(width: 12, height: 12)
            .overlay(Circle().stroke(Palette.canvas, lineWidth: 2))
            .accessibilityHidden(true)
    }

    private var fill: Color {
        switch status {
        case .online:   return .green
        case .recently: return .yellow
        case .offline:  return Color(.systemGray4)
        }
    }
}

// MARK: - File-backed image with a small memory cache

/// Loads a local JPEG off the main thread, downsampled to what the view
/// actually needs, and keeps it in an `NSCache` so scrolling a long list does
/// not re-decode the same avatar over and over.
struct CachedFileImage: View {
    let url: URL
    var maxPixel: CGFloat = 256

    @State private var image: UIImage?

    init(url: URL, maxPixel: CGFloat = 256) {
        self.url = url
        self.maxPixel = maxPixel
        // Already decoded: show it on the first frame instead of an empty
        // one, so rows scrolling back into view don't flash.
        _image = State(initialValue: LocalImageCache.shared.cached(at: url, maxPixel: maxPixel))
    }

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Color.clear
            }
        }
        // The size is part of the id: a photo moving to the front of a stack
        // asks for a sharper copy, and keeps the softer one until it lands.
        .task(id: "\(url.path)#\(Int(maxPixel))") {
            image = await LocalImageCache.shared.image(at: url, maxPixel: maxPixel)
        }
    }
}

nonisolated final class LocalImageCache: @unchecked Sendable {

    static let shared = LocalImageCache()

    private let cache = NSCache<NSString, UIImage>()
    /// Decodes in progress, so a photo asked for by its bubble, its stack
    /// card and the viewer at once is decoded once.
    private var inFlight: [NSString: Task<UIImage?, Never>] = [:]
    private let lock = NSLock()

    private init() {
        cache.countLimit = 120
        // Count alone let a few full-screen photos (2400 px, ~23 MB each)
        // hold a lot of memory. Cap the decoded bytes too, and let go of
        // everything when the system asks.
        cache.totalCostLimit = 80 * 1024 * 1024
        NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification,
                                               object: nil, queue: nil) { [cache] _ in
            cache.removeAllObjects()
        }
    }

    /// Decoded size in bytes, for the cache's cost limit.
    private static func cost(of image: UIImage) -> Int {
        if let cg = image.cgImage { return cg.bytesPerRow * cg.height }
        return Int(image.size.width * image.scale * image.size.height * image.scale * 4)
    }

    private func key(_ url: URL, _ maxPixel: CGFloat) -> NSString {
        "\(url.path)#\(Int(maxPixel))" as NSString
    }

    /// The image if it is already decoded at this size; never touches disk.
    func cached(at url: URL, maxPixel: CGFloat) -> UIImage? {
        cache.object(forKey: key(url, maxPixel))
    }

    func image(at url: URL, maxPixel: CGFloat) async -> UIImage? {
        let cacheKey = key(url, maxPixel)
        if let hit = cache.object(forKey: cacheKey) { return hit }

        let task: Task<UIImage?, Never> = lock.withLock {
            if let running = inFlight[cacheKey] { return running }
            let task = Task.detached(priority: .utility) { [cache] () -> UIImage? in
                let loaded = LocalImageCache.downsample(at: url, maxPixel: maxPixel)
                if let loaded { cache.setObject(loaded, forKey: cacheKey, cost: Self.cost(of: loaded)) }
                return loaded
            }
            inFlight[cacheKey] = task
            return task
        }
        let loaded = await task.value
        lock.withLock { _ = inFlight.removeValue(forKey: cacheKey) }
        return loaded
    }

    /// Starts decoding so the image is ready when it is shown.
    func prefetch(_ url: URL, maxPixel: CGFloat) {
        guard cached(at: url, maxPixel: maxPixel) == nil else { return }
        Task { _ = await image(at: url, maxPixel: maxPixel) }
    }

    func purge() {
        cache.removeAllObjects()
    }

    /// Decodes straight to `maxPixel` on the long edge, upright. ImageIO
    /// never builds the full-size bitmap: a 12 MP photo would be ~48 MB
    /// decoded before being shrunk.
    nonisolated static func downsample(at url: URL, maxPixel: CGFloat) -> UIImage? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, options) else { return nil }
        return downsample(source, maxPixel: maxPixel)
    }

    nonisolated static func downsample(_ data: Data, maxPixel: CGFloat) -> UIImage? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, options) else { return nil }
        return downsample(source, maxPixel: maxPixel)
    }

    private nonisolated static func downsample(_ source: CGImageSource, maxPixel: CGFloat) -> UIImage? {
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: max(Int(maxPixel), 1),
        ] as CFDictionary
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return nil }
        return UIImage(cgImage: cg)
    }

    /// Shrinks an image already in memory (the camera hands one over).
    nonisolated static func downscale(_ image: UIImage, maxPixel: CGFloat) -> UIImage {
        let longest = max(image.size.width, image.size.height)
        guard longest > maxPixel, longest > 0 else { return image }
        let scale = maxPixel / longest
        let target = CGSize(width: (image.size.width * scale).rounded(),
                            height: (image.size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
    }
}

extension View {
    /// The source of a round avatar's zoom into its full-screen photo.
    ///
    /// The zoom transition only sees the view's rectangular frame: without the
    /// shape it flies back as a square with its own background and shadow, and
    /// only then turns into the circle. Telling it the circle (and the hero's
    /// shadow, when there is one) makes it land exactly as the avatar looks.
    /// It only takes rounded rectangles, so the circle is one with a corner
    /// radius of half the avatar's `size`.
    func avatarZoomSource(id: some Hashable, in namespace: Namespace.ID,
                          size: CGFloat, shadow: Bool = false) -> some View {
        matchedTransitionSource(id: id, in: namespace) { source in
            source
                .clipShape(RoundedRectangle(cornerRadius: size / 2, style: .circular))
                .shadow(color: shadow ? Palette.shadow : .clear, radius: shadow ? 12 : 0, y: shadow ? 6 : 0)
        }
    }
}
