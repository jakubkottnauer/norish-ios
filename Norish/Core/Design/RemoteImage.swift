import ImageIO
import SwiftUI
import UIKit

/// Loads recipe photos from the user's server. AsyncImage can't send the session cookie or API key,
/// and a private server serves photos only to someone signed in, so this fetches with credentials,
/// sent only to the server itself: a YouTube still or a provider's avatar goes without them.
actor ImagePipeline {
    static let shared = ImagePipeline()

    private struct Key: Hashable, Sendable {
        let url: URL
        /// The longest side the image is decoded to, in pixels; 0 is full size.
        let maxPixels: Int
    }

    private final class Load {
        let task: Task<UIImage?, Never>
        var waiting = 0
        var cancelled = 0
        init(task: Task<UIImage?, Never>) { self.task = task }
    }

    /// Thread-safe on its own, so a view can look in it while drawing, without a hop to this actor.
    nonisolated(unsafe) private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 120 * 1024 * 1024
        return cache
    }()
    private var inFlight: [Key: Load] = [:]

    nonisolated static func cached(_ url: URL, maxPixels: Int = 0) -> UIImage? {
        cache.object(forKey: name(Key(url: url, maxPixels: maxPixels)))
    }

    private nonisolated static func name(_ key: Key) -> NSString {
        "\(key.maxPixels)|\(key.url.absoluteString)" as NSString
    }

    /// The image, decoded no larger than `maxPixels` on its longest side (0 for full size).
    /// A load that every caller has given up on (cells scrolled away) is cancelled.
    func image(for url: URL, maxPixels: Int = 0, server: URL?, credential: Credential?) async -> UIImage? {
        let key = Key(url: url, maxPixels: maxPixels)
        if let hit = Self.cache.object(forKey: Self.name(key)) { return hit }

        let load: Load
        if let running = inFlight[key] {
            load = running
        } else {
            let credential = server.map { ServerAddress.isSameOrigin(url, as: $0) } == true ? credential : nil
            load = Load(task: Task.detached { await Self.fetch(url, maxPixels: maxPixels, credential: credential) })
            inFlight[key] = load
        }
        load.waiting += 1
        let image = await withTaskCancellationHandler {
            await load.task.value
        } onCancel: {
            Task { await self.gaveUp(on: key) }
        }
        load.waiting -= 1
        if inFlight[key] === load, load.waiting == 0 { inFlight[key] = nil }
        if let image {
            Self.cache.setObject(image, forKey: Self.name(key), cost: Self.cost(of: image))
        }
        return image
    }

    private func gaveUp(on key: Key) {
        // Everyone still waiting has been cancelled: nothing will show this image.
        guard let load = inFlight[key] else { return }
        load.cancelled += 1
        if load.cancelled >= load.waiting { load.task.cancel() }
    }

    @concurrent private static func fetch(_ url: URL, maxPixels: Int, credential: Credential?) async -> UIImage? {
        var request = URLRequest(url: url)
        for (name, value) in credential?.headers ?? [:] {
            request.setValue(value, forHTTPHeaderField: name)
        }
        guard let (data, response) = try? await URLSession.norish.data(for: request),
              (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? false,
              !Task.isCancelled
        else { return nil }
        return decode(data, maxPixels: maxPixels)
    }

    /// Decodes off the main thread, at the size it is shown, so a grid of thumbnails neither
    /// stutters nor fills the cache with full-size bitmaps.
    private nonisolated static func decode(_ data: Data, maxPixels: Int) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { return nil }
        if maxPixels > 0 {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixels,
            ]
            if let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
                return UIImage(cgImage: thumbnail)
            }
        }
        guard let image = UIImage(data: data) else { return nil }
        return image.preparingForDisplay() ?? image
    }

    private nonisolated static func cost(of image: UIImage) -> Int {
        guard let cg = image.cgImage else { return Int(image.size.width * image.size.height * image.scale * image.scale * 4) }
        return cg.bytesPerRow * cg.height
    }
}

struct RemoteImage<Placeholder: View>: View {
    let url: URL?
    var contentMode: ContentMode = .fill
    /// The longest side to decode to, in pixels, for small images (thumbnails, avatars);
    /// nil decodes the photo at full size.
    var maxPixelSize: Int?
    @ViewBuilder var placeholder: () -> Placeholder

    @Environment(Session.self) private var session
    @State private var loaded: (url: URL, image: UIImage)?

    init(url: URL?, contentMode: ContentMode = .fill, maxPixelSize: Int? = nil, @ViewBuilder placeholder: @escaping () -> Placeholder) {
        self.url = url
        self.contentMode = contentMode
        self.maxPixelSize = maxPixelSize
        self.placeholder = placeholder
    }

    /// What to show now: the image loaded for this URL, or one already in the cache, so a cell
    /// scrolled back into view shows its photo at once rather than a placeholder for a frame.
    private var image: UIImage? {
        guard let url else { return nil }
        if let loaded, loaded.url == url { return loaded.image }
        return ImagePipeline.cached(url, maxPixels: maxPixelSize ?? 0)
    }

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
                    .transition(.opacity)
            } else {
                placeholder()
            }
        }
        .task(id: url) {
            guard let url, image == nil else { return }
            let fetched = await ImagePipeline.shared.image(
                for: url, maxPixels: maxPixelSize ?? 0, server: session.server, credential: session.credential
            )
            // A newer URL's load owns the view now (or it went away).
            guard !Task.isCancelled, let fetched, url == self.url else { return }
            withAnimation(.easeOut(duration: 0.25)) { loaded = (url, fetched) }
        }
    }
}

/// What stands in for a recipe without a photo: a soft gradient and the dish's initial.
struct RecipePlaceholder: View {
    let name: String

    var body: some View {
        // A stable hue per name (hashValue changes every launch).
        let hue = Double(name.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) % 360 }) / 360
        LinearGradient(
            colors: [Color(hue: hue, saturation: 0.35, brightness: 0.92), Color(hue: hue, saturation: 0.5, brightness: 0.75)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        .overlay {
            Image(systemName: "fork.knife")
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(.white.opacity(0.7))
        }
    }
}
