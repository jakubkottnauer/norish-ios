import Foundation
import ImageIO
import UIKit
import UniformTypeIdentifiers

/// Photos of a recipe (a cookbook page, a handwritten card) prepared for the server's AI. The app
/// and the Share extension both send them.
nonisolated enum RecipePhotos {
    /// The server reads at most this many at once.
    static let limit = 10
    /// Big enough to read small print, small enough to upload quickly.
    static let longestSide = 2400

    /// A JPEG of an image file (HEIC, PNG, JPEG…), upright and no larger than `longestSide`.
    /// ImageIO scales it while decoding, so a 48-megapixel photo never sits whole in memory,
    /// which a Share extension's small allowance could not take.
    static func jpeg(_ data: Data) -> Data? {
        CGImageSourceCreateWithData(data as CFData, nil).flatMap(jpeg)
    }

    /// A JPEG of the image file at `url`, read straight from disk: the original is never loaded
    /// whole, only the scaled-down picture is decoded.
    static func jpeg(contentsOf url: URL) -> Data? {
        // Don't cache the decoded original; only the thumbnail is wanted.
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        return CGImageSourceCreateWithURL(url as CFURL, options).flatMap(jpeg)
    }

    private static func jpeg(_ source: CGImageSource) -> Data? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: longestSide,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let out = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? out as Data : nil
    }

    /// A JPEG of a photo just taken with the camera.
    static func jpeg(_ image: UIImage) -> Data? {
        let size = image.size
        let scale = min(1, CGFloat(longestSide) / max(size.width, size.height))
        let target = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let resized = UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
        return resized.jpegData(compressionQuality: 0.8)
    }

    /// JPEGs of image files, in order, off the main thread; files that aren't images are skipped.
    @concurrent static func jpegs(_ files: [Data]) async -> [Data] {
        files.prefix(limit).compactMap(jpeg)
    }

    /// A JPEG of the image an item provider holds, made from its file while the provider still
    /// keeps it, so only the small JPEG stays in memory. `nil` if it isn't an image.
    static func jpeg(from provider: NSItemProvider) async -> Data? {
        await withCheckedContinuation { (continuation: CheckedContinuation<Data?, Never>) in
            _ = provider.loadFileRepresentation(for: .image, openInPlace: false) { url, _, _ in
                // The file goes away when this returns, so it is read here, on the provider's queue.
                continuation.resume(returning: url.flatMap { jpeg(contentsOf: $0) })
            }
        }
    }
}
