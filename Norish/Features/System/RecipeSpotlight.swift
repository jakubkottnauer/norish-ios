import CoreSpotlight
import Foundation
import UniformTypeIdentifiers

/// Puts the library's recipes in Spotlight, so searching the phone for "carbonara" finds the
/// household's recipe and opens it here.
enum RecipeSpotlight {
    private static let domain = "recipes"
    /// What this launch has already handed Spotlight, by recipe: a refresh or another page
    /// sends only recipes that are new or changed since.
    private static var indexed: [String: Int] = [:]

    static func index(_ recipes: [RecipeSummary]) {
        let fresh = recipes.filter { indexed[$0.id] != fingerprint($0) }
        let items = fresh.map { recipe in
            let attributes = CSSearchableItemAttributeSet(contentType: .content)
            attributes.title = recipe.name
            attributes.contentDescription = recipe.description
            attributes.keywords = recipe.tags.map(\.name)
            attributes.contentURL = AppRoute.url(recipe: recipe.id)
            return CSSearchableItem(uniqueIdentifier: recipe.id, domainIdentifier: domain, attributeSet: attributes)
        }
        guard !items.isEmpty else { return }
        for recipe in fresh { indexed[recipe.id] = fingerprint(recipe) }
        CSSearchableIndex.default().indexSearchableItems(items) { _ in }
    }

    /// A recipe that was deleted, here or anywhere else, or that this account can no longer open.
    static func forget(_ ids: [String]) {
        guard !ids.isEmpty else { return }
        for id in ids { indexed[id] = nil }
        CSSearchableIndex.default().deleteSearchableItems(withIdentifiers: ids) { _ in }
    }

    /// Signing out or changing household takes the recipes out of Spotlight: they belong to that
    /// account and household.
    static func clear() {
        indexed = [:]
        CSSearchableIndex.default().deleteSearchableItems(withDomainIdentifiers: [domain]) { _ in }
    }

    private static func fingerprint(_ recipe: RecipeSummary) -> Int {
        var hasher = Hasher()
        hasher.combine(recipe.name)
        hasher.combine(recipe.description)
        hasher.combine(recipe.tags)
        return hasher.finalize()
    }
}
