import Foundation
import Testing
@testable import Norish

struct ImportTests {
    @Test func findsTheWebPageInWhatWasShared() {
        #expect(RecipeImportAPI.webPage(in: " https://example.com/pancakes ")?.absoluteString == "https://example.com/pancakes")
        // Apps often share a title and a link as one piece of text.
        #expect(RecipeImportAPI.webPage(in: "Easy pancakes https://example.com/r/1 via Good Food")?.absoluteString
            == "https://example.com/r/1")
        #expect(RecipeImportAPI.webPage(in: "www.example.com/soup")?.host() == "www.example.com")
        #expect(RecipeImportAPI.webPage(in: "no link here") == nil)
        #expect(RecipeImportAPI.webPage(in: "mailto:someone@example.com") == nil)
    }
}
