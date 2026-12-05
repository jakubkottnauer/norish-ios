import Foundation

/// A line on the household's grocery list (`groceries.list`).
struct Grocery: Codable, Identifiable, Hashable, Sendable {
    let id: String
    var name: String?
    var amount: Double?
    var unit: String?
    var isDone: Bool
    var sortOrder: Int
    var version: Int
    var storeId: String?
    var recipeIngredientId: String?
    var recurringGroceryId: String?

    var displayName: String { name?.isEmpty == false ? name! : String(localized: "Unnamed item") }

    var quantity: String? { IngredientFormat.quantity(amount: amount, unit: unit, scale: 1) }
}

struct GroceryList: Decodable, Sendable {
    struct RecipeRef: Decodable, Hashable, Sendable {
        let recipeId: String
        let recipeName: String
    }

    let groceries: [Grocery]
    let recipeMap: [String: RecipeRef]
}

/// A row of a mutation the server answers with `{success, stale}`: stale means someone else
/// changed the row first, so the list should be read again.
struct MutationResult: Decodable, Sendable {
    let success: Bool
    let stale: Bool?
}

/// A Store from `stores.list`; only what the list needs to title a group.
struct Store: Decodable, Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let sortOrder: Int?
}
