import Testing
import UIKit
@testable import Norish

struct RecipePhotosTests {
    private func png(width: CGFloat, height: CGFloat) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).pngData { context in
            UIColor.orange.setFill()
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
    }

    @Test func aLargePhotoIsScaledToTheLongestSide() throws {
        let jpeg = try #require(RecipePhotos.jpeg(png(width: 3600, height: 1200)))
        let image = try #require(UIImage(data: jpeg))
        #expect(image.size == CGSize(width: 2400, height: 800))
    }

    @Test func aSmallPhotoKeepsItsSize() throws {
        let jpeg = try #require(RecipePhotos.jpeg(png(width: 800, height: 600)))
        #expect(UIImage(data: jpeg)?.size == CGSize(width: 800, height: 600))
    }

    @Test func filesThatAreNotImagesAreSkipped() async {
        let jpegs = await RecipePhotos.jpegs([Data("not an image".utf8), png(width: 10, height: 10)])
        #expect(jpegs.count == 1)
    }
}
