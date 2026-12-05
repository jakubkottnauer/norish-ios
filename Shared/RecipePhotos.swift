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
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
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
}
