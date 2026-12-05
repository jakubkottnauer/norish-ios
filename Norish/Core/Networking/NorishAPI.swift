import Foundation

/// The procedures the app calls, typed. Each maps one-to-one onto a Norish tRPC procedure.
struct NorishAPI: Sendable {
    let client: TRPCClient

    // MARK: Recipes

    struct RecipeListInput: Encodable, Sendable {
        var cursor: Int?
        var limit: Int?
        var search: String?
    }

    func recipes(search: String? = nil, cursor: Int? = nil, limit: Int = 40) async throws -> RecipePage {
        let search = search?.trimmingCharacters(in: .whitespaces)
        return try await client.query(
            "recipes.list",
            input: RecipeListInput(cursor: cursor, limit: limit, search: search?.isEmpty == false ? search : nil)
        )
    }

    func recipe(id: String) async throws -> Recipe {
        struct Input: Encodable, Sendable { let id: String }
        return try await client.query("recipes.get", input: Input(id: id))
    }

    // MARK: Groceries

    func groceries() async throws -> GroceryList {
        try await client.query("groceries.list")
    }

    func stores() async throws -> [Store] {
        try await client.query("stores.list")
    }

    struct RowRef: Encodable, Sendable {
        let id: String
        let version: Int
    }

    func setDone(_ groceries: [Grocery], done: Bool) async throws -> MutationResult {
        struct Input: Encodable, Sendable { let groceries: [RowRef]; let isDone: Bool }
        return try await client.mutation(
            "groceries.toggle",
            input: Input(groceries: groceries.map { RowRef(id: $0.id, version: $0.version) }, isDone: done)
        )
    }

    func delete(_ groceries: [Grocery]) async throws -> MutationResult {
        struct Input: Encodable, Sendable { let groceries: [RowRef] }
        return try await client.mutation(
            "groceries.delete",
            input: Input(groceries: groceries.map { RowRef(id: $0.id, version: $0.version) })
        )
    }

    struct NewGrocery: Encodable, Sendable {
        var id: String = UUID().uuidString.lowercased()
        var name: String?
        var unit: String?
        var amount: Double?
        var recipeIngredientId: String?

        // `name`, `unit` and `amount` are required keys that may be null, so encode nulls explicitly.
        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(id, forKey: .id)
            try c.encode(name, forKey: .name)
            try c.encode(unit, forKey: .unit)
            try c.encode(amount, forKey: .amount)
            try c.encodeIfPresent(recipeIngredientId, forKey: .recipeIngredientId)
        }

        enum CodingKeys: String, CodingKey { case id, name, unit, amount, recipeIngredientId }
    }

    /// A line given only as text keeps that text as its name; the server does not read an amount out of it.
    func addGroceries(_ items: [NewGrocery]) async throws {
        _ = try await createGroceries(items)
    }

    /// The groceries the lines became: a new one each, or one already on the list a line merged into.
    func createGroceries(_ items: [NewGrocery]) async throws -> [String] {
        struct Created: Decodable, Sendable { let ids: [String] }
        return try await client.mutation("groceries.create", input: items, as: Created.self).ids
    }

    // MARK: Plan

    func plannedItems(from start: Date, to end: Date) async throws -> [PlannedItem] {
        struct Input: Encodable, Sendable { let startISO: String; let endISO: String }
        return try await client.query(
            "calendar.listItems",
            input: Input(startISO: DayKey.string(start), endISO: DayKey.string(end))
        )
    }

    // MARK: User

    struct Me: Decodable, Sendable {
        struct User: Decodable, Sendable {
            let id: String
            let email: String?
            let name: String?
            let image: String?
        }
        let user: User
    }

    func me() async throws -> Me.User {
        try await client.query("user.get", as: Me.self).user
    }
}

extension Session {
    var api: NorishAPI? { client.map(NorishAPI.init) }
}
