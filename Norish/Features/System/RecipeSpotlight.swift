import CoreSpotlight
import Foundation
import UniformTypeIdentifiers

/// Puts the library's recipes in Spotlight, so searching the phone for "carbonara" finds the
/// household's recipe and opens it here.
enum RecipeSpotlight {
    private static let domain = "recipes"

    static func index(_ recipes: [RecipeSummary]) {
        let items = recipes.map { recipe in
            let attributes = CSSearchableItemAttributeSet(contentType: .content)
            attributes.title = recipe.name
            attributes.contentDescription = recipe.description
            attributes.keywords = recipe.tags.map(\.name)
            attributes.contentURL = AppRoute.url(recipe: recipe.id)
            return CSSearchableItem(uniqueIdentifier: recipe.id, domainIdentifier: domain, attributeSet: attributes)
        }
        guard !items.isEmpty else { return }
        CSSearchableIndex.default().indexSearchableItems(items) { _ in }
    }

    static func forget(_ id: String) {
        CSSearchableIndex.default().deleteSearchableItems(withIdentifiers: [id]) { _ in }
    }

    /// Signing out takes the recipes out of Spotlight: they belong to that account.
    static func clear() {
        CSSearchableIndex.default().deleteSearchableItems(withDomainIdentifiers: [domain]) { _ in }
    }
}
