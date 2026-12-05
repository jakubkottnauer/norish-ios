import Foundation

/// The procedures the app calls, typed. Each maps one-to-one onto a Norish tRPC procedure.
nonisolated struct NorishAPI: Sendable {
    let client: TRPCClient

    // MARK: Recipes

    struct RecipeListInput: Encodable, Sendable {
        var cursor: Int?
        var limit: Int?
        var search: String?
        var categories: [String]?
        var tags: [String]?
        var filterMode: String?
        var sortMode: String?
        var minRating: Int?
        var maxCookingTime: Int?
        var type = "recipes"
        var favoritesOnly: Bool?
        var pantryOnly: Bool?
    }

    /// The library's recipes (`library.list`, recipes only), which can also narrow to favourites
    /// and to what the pantry covers.
    func recipes(
        search: String? = nil, filter: RecipeFilter = RecipeFilter(), cursor: Int? = nil, limit: Int = 40
    ) async throws -> RecipePage {
        struct Page: Decodable, Sendable {
            struct Item: Decodable, Sendable { let kind: String; let recipe: RecipeSummary? }
            let items: [Item]
            let total: Int
            let nextCursor: Int?
        }
        let search = search?.trimmingCharacters(in: .whitespaces)
        let page: Page = try await client.query(
            "library.list",
            input: RecipeListInput(
                cursor: cursor, limit: limit, search: search?.isEmpty == false ? search : nil,
                categories: filter.category.map { [$0] },
                tags: filter.tags.isEmpty ? nil : filter.tags.sorted(),
                // Tags narrow: a recipe has every one picked.
                filterMode: filter.tags.count > 1 ? "AND" : nil,
                sortMode: filter.sort.rawValue,
                minRating: filter.minRating,
                maxCookingTime: filter.maxMinutes,
                favoritesOnly: filter.favoritesOnly ? true : nil,
                pantryOnly: filter.pantryOnly ? true : nil
            )
        )
        return RecipePage(recipes: page.items.compactMap(\.recipe), total: page.total, nextCursor: page.nextCursor)
    }

    // MARK: Cookbooks

    func cookbooks() async throws -> [Cookbook] {
        struct Input: Encodable, Sendable { let limit: Int; let sortMode: String }
        struct Output: Decodable, Sendable { let cookbooks: [Cookbook] }
        return try await client.query("cookbooks.list", input: Input(limit: 200, sortMode: "titleAsc"), as: Output.self).cookbooks
    }

    /// The cookbooks this user may add recipes to.
    func editableCookbooks() async throws -> [Cookbook] {
        try await client.query("cookbooks.editable", as: [Cookbook].self)
    }

    /// The cookbooks a recipe is in.
    func cookbooks(holding recipeId: String) async throws -> [Cookbook] {
        struct Input: Encodable, Sendable { let recipeId: String }
        return try await client.query("cookbooks.forRecipe", input: Input(recipeId: recipeId), as: [Cookbook].self)
    }

    func recipes(in cookbook: Cookbook, cursor: Int = 0, limit: Int = 40) async throws -> RecipePage {
        struct Input: Encodable, Sendable { let cookbookId: String; let cursor: Int; let limit: Int; let sortMode: String }
        return try await client.query(
            "cookbooks.recipes",
            input: Input(cookbookId: cookbook.id, cursor: cursor, limit: limit, sortMode: "titleAsc")
        )
    }

    @discardableResult
    func createCookbook(title: String, recipeIds: [String] = []) async throws -> Cookbook {
        struct Input: Encodable, Sendable { let id: String; let title: String; let recipeIds: [String] }
        return try await client.mutation(
            "cookbooks.create",
            input: Input(id: UUID().uuidString.lowercased(), title: title, recipeIds: recipeIds)
        )
    }

    func rename(_ cookbook: Cookbook, to title: String) async throws {
        struct Input: Encodable, Sendable { let id: String; let version: Int; let title: String }
        _ = try await client.mutation(
            "cookbooks.update", input: Input(id: cookbook.id, version: cookbook.version, title: title), as: Ignored.self
        )
    }

    func delete(_ cookbook: Cookbook) async throws {
        struct Input: Encodable, Sendable { let id: String; let version: Int }
        _ = try await client.mutation("cookbooks.remove", input: Input(id: cookbook.id, version: cookbook.version), as: Ignored.self)
    }

    func file(_ recipeIds: [String], in cookbook: Cookbook, _ isMember: Bool) async throws {
        struct Input: Encodable, Sendable { let cookbookId: String; let recipeIds: [String]; let isMember: Bool }
        _ = try await client.mutation(
            "cookbooks.setMembership",
            input: Input(cookbookId: cookbook.id, recipeIds: recipeIds, isMember: isMember),
            as: Ignored.self
        )
    }

    // MARK: Favourites and ratings

    func favoriteIDs() async throws -> Set<String> {
        struct Output: Decodable, Sendable { let favoriteIds: [String] }
        let output: Output = try await client.query("favorites.list")
        return Set(output.favoriteIds)
    }

    func setFavorite(_ recipeId: String, _ isFavorite: Bool) async throws {
        struct Input: Encodable, Sendable { let recipeId: String; let isFavorite: Bool }
        _ = try await client.mutation(
            "favorites.toggle", input: Input(recipeId: recipeId, isFavorite: isFavorite), as: Ignored.self
        )
    }

    struct Ratings: Sendable, Equatable {
        var mine: Int?
        var average: Double?
        var count: Int
    }

    func ratings(of recipeId: String) async throws -> Ratings {
        struct Input: Encodable, Sendable { let recipeId: String }
        struct Mine: Decodable, Sendable { let userRating: Int? }
        struct Average: Decodable, Sendable { let averageRating: Double?; let ratingCount: Int }
        let m: Mine = try await client.query("ratings.getUserRating", input: Input(recipeId: recipeId))
        let a: Average = try await client.query("ratings.getAverage", input: Input(recipeId: recipeId))
        return Ratings(mine: m.userRating, average: a.averageRating, count: a.ratingCount)
    }

    /// Rates the recipe 1 to 5, or clears the rating with nil.
    func rate(_ recipeId: String, _ rating: Int?) async throws {
        struct Input: Encodable, Sendable {
            let recipeId: String; let rating: Int?
            func encode(to encoder: Encoder) throws {
                var c = encoder.container(keyedBy: CodingKeys.self)
                try c.encode(recipeId, forKey: .recipeId)
                try c.encode(rating, forKey: .rating)  // null clears it
            }
            enum CodingKeys: String, CodingKey { case recipeId, rating }
        }
        _ = try await client.mutation("ratings.rate", input: Input(recipeId: recipeId, rating: rating), as: Ignored.self)
    }

    /// What browsing offers: the categories in use, each with a photo, and the most used tags.
    struct Discover: Decodable, Sendable {
        struct Category: Decodable, Hashable, Sendable {
            let name: String
            let image: String?
        }
        let categories: [Category]
        let tags: [String]
    }

    func discover() async throws -> Discover {
        try await client.query("library.discover")
    }

    /// Switches the recipe's measurements; the server answers at once and converts in the background.
    func convert(_ recipe: Recipe, to system: MeasurementSystem) async throws {
        struct Input: Encodable, Sendable { let recipeId: String; let targetSystem: String; let version: Int }
        _ = try await client.mutation(
            "recipes.convertMeasurements",
            input: Input(recipeId: recipe.id, targetSystem: system.rawValue, version: recipe.version),
            as: Ignored.self
        )
    }

    struct UpdateResult: Decodable, Sendable {
        let stale: Bool
        let version: Int?
    }

    func setNotes(_ notes: String?, of recipe: Recipe) async throws -> UpdateResult {
        struct Data: Encodable, Sendable {
            let notes: String?
            func encode(to encoder: Encoder) throws {
                var c = encoder.container(keyedBy: CodingKeys.self)
                try c.encode(notes, forKey: .notes)  // null clears the note
            }
            enum CodingKeys: String, CodingKey { case notes }
        }
        struct Input: Encodable, Sendable { let id: String; let version: Int; let data: Data }
        return try await client.mutation(
            "recipes.update", input: Input(id: recipe.id, version: recipe.version, data: Data(notes: notes))
        )
    }

    // MARK: Share links

    func shareLinks(of recipeId: String) async throws -> [RecipeShare] {
        struct Input: Encodable, Sendable { let recipeId: String }
        return try await client.query("recipes.shareList", input: Input(recipeId: recipeId))
    }

    /// Makes a link anyone can open without an account. The server keeps only a hash of its
    /// token, so this is the one moment the address can be read.
    func createShareLink(for recipeId: String, lasting: RecipeShare.Lifetime) async throws -> URL {
        struct Input: Encodable, Sendable { let recipeId: String; let expiresIn: String }
        struct Created: Decodable, Sendable { let url: String }
        let created: Created = try await client.mutation(
            "recipes.shareCreate", input: Input(recipeId: recipeId, expiresIn: lasting.rawValue)
        )
        guard let url = URL(string: created.url, relativeTo: client.server)?.absoluteURL else {
            throw APIError.transport(String(localized: "The server sent an unusable link."))
        }
        return url
    }

    func revoke(_ share: RecipeShare) async throws {
        try await shareMutation("recipes.shareRevoke", share)
    }

    func reactivate(_ share: RecipeShare) async throws {
        try await shareMutation("recipes.shareReactivate", share)
    }

    func delete(_ share: RecipeShare) async throws {
        try await shareMutation("recipes.shareDelete", share)
    }

    private func shareMutation(_ path: String, _ share: RecipeShare) async throws {
        struct Input: Encodable, Sendable { let id: String; let version: Int }
        _ = try await client.mutation(path, input: Input(id: share.id, version: share.version), as: Ignored.self)
    }

    /// Saves an edited recipe. `stale` means someone saved it in the meantime: nothing changed.
    func update(_ recipe: Recipe, with edit: RecipeEdit) async throws -> Bool {
        struct Input: Encodable, Sendable { let id: String; let version: Int; let data: RecipeEdit }
        struct Output: Decodable, Sendable { let stale: Bool }
        return try await client.mutation(
            "recipes.update", input: Input(id: recipe.id, version: recipe.version, data: edit), as: Output.self
        ).stale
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

    /// Rewrites a line from text ("2 kg potatoes"), which the server reads into amount, unit and name,
    /// and files it under a store, or none.
    func update(_ grocery: Grocery, raw: String, storeId: String?) async throws -> MutationResult {
        struct Input: Encodable, Sendable {
            let groceryId: String; let raw: String; let version: Int; let storeId: String?
            func encode(to encoder: Encoder) throws {
                var c = encoder.container(keyedBy: CodingKeys.self)
                try c.encode(groceryId, forKey: .groceryId)
                try c.encode(raw, forKey: .raw)
                try c.encode(version, forKey: .version)
                try c.encode(storeId, forKey: .storeId)  // null takes it out of its store
            }
            enum CodingKeys: String, CodingKey { case groceryId, raw, version, storeId }
        }
        return try await client.mutation(
            "groceries.update", input: Input(groceryId: grocery.id, raw: raw, version: grocery.version, storeId: storeId)
        )
    }

    /// Adds a line that comes back on its schedule once ticked off.
    func createRecurring(raw: String, repeats: Repeat, storeId: String?) async throws {
        struct Input: Encodable, Sendable {
            let id: String; let name: String; let amount: Double?; let unit: String?
            let recurrenceRule: Repeat.Rule; let recurrenceInterval: Int; let recurrenceWeekday: Int?
            let nextPlannedFor: String; let storeId: String?
            func encode(to encoder: Encoder) throws {
                var c = encoder.container(keyedBy: CodingKeys.self)
                try c.encode(id, forKey: .id)
                try c.encode(name, forKey: .name)
                try c.encode(amount, forKey: .amount)
                try c.encode(unit, forKey: .unit)
                try c.encode(recurrenceRule, forKey: .recurrenceRule)
                try c.encode(recurrenceInterval, forKey: .recurrenceInterval)
                try c.encode(recurrenceWeekday, forKey: .recurrenceWeekday)
                try c.encode(nextPlannedFor, forKey: .nextPlannedFor)
                try c.encodeIfPresent(storeId, forKey: .storeId)
            }
            enum CodingKeys: String, CodingKey {
                case id, name, amount, unit, recurrenceRule, recurrenceInterval, recurrenceWeekday, nextPlannedFor, storeId
            }
        }
        let parsed = GroceryText(raw)
        _ = try await client.mutation(
            "groceries.createRecurring",
            input: Input(
                id: UUID().uuidString.lowercased(), name: parsed.name, amount: parsed.amount, unit: parsed.unit,
                recurrenceRule: repeats.rule, recurrenceInterval: repeats.interval, recurrenceWeekday: nil,
                nextPlannedFor: DayKey.string(.now), storeId: storeId
            ),
            as: Ignored.self
        )
    }

    func updateRecurring(_ recurring: RecurringGrocery, of grocery: Grocery, repeats: Repeat) async throws {
        struct Data: Encodable, Sendable { let recurrenceRule: Repeat.Rule; let recurrenceInterval: Int }
        struct Input: Encodable, Sendable {
            let recurringGroceryId: String; let recurringVersion: Int
            let groceryId: String; let groceryVersion: Int; let data: Data
        }
        _ = try await client.mutation(
            "groceries.updateRecurring",
            input: Input(recurringGroceryId: recurring.id, recurringVersion: recurring.version,
                         groceryId: grocery.id, groceryVersion: grocery.version,
                         data: Data(recurrenceRule: repeats.rule, recurrenceInterval: repeats.interval)),
            as: Ignored.self
        )
    }

    /// Stops a line repeating, keeping the line (as the text given) on the list.
    func detachRecurring(_ recurring: RecurringGrocery, of grocery: Grocery, raw: String, storeId: String?) async throws {
        struct Input: Encodable, Sendable {
            let recurringGroceryId: String; let recurringVersion: Int
            let groceryId: String; let groceryVersion: Int; let raw: String; let storeId: String?
        }
        _ = try await client.mutation(
            "groceries.detachRecurring",
            input: Input(recurringGroceryId: recurring.id, recurringVersion: recurring.version,
                         groceryId: grocery.id, groceryVersion: grocery.version, raw: raw, storeId: storeId),
            as: Ignored.self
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

    /// Puts a recipe, or a note when `recipeId` is nil, on a day and slot.
    func plan(recipeId: String?, title: String? = nil, on day: Date, slot: PlannedItem.Slot) async throws {
        struct Input: Encodable, Sendable {
            let date: String; let slot: PlannedItem.Slot; let itemType: String
            let recipeId: String?; let title: String?
        }
        _ = try await client.mutation(
            "calendar.createItem",
            input: Input(date: DayKey.string(day), slot: slot, itemType: recipeId == nil ? "note" : "recipe",
                         recipeId: recipeId, title: title),
            as: Ignored.self
        )
    }

    func move(_ item: PlannedItem, to day: Date, slot: PlannedItem.Slot) async throws {
        struct Input: Encodable, Sendable {
            let itemId: String; let version: Int; let targetDate: String; let targetSlot: PlannedItem.Slot
        }
        _ = try await client.mutation(
            "calendar.moveItem",
            input: Input(itemId: item.id, version: item.version, targetDate: DayKey.string(day), targetSlot: slot),
            as: Ignored.self
        )
    }

    func rename(_ item: PlannedItem, to title: String) async throws {
        struct Input: Encodable, Sendable { let itemId: String; let version: Int; let title: String }
        _ = try await client.mutation(
            "calendar.editItem", input: Input(itemId: item.id, version: item.version, title: title), as: Ignored.self
        )
    }

    func remove(_ item: PlannedItem) async throws {
        struct Input: Encodable, Sendable { let itemId: String; let version: Int }
        _ = try await client.mutation(
            "calendar.deleteItem", input: Input(itemId: item.id, version: item.version), as: Ignored.self
        )
    }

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

// MARK: Pantry

nonisolated extension NorishAPI {
    /// Every food the household keeps at home.
    func pantry() async throws -> [PantryItem] {
        try await client.query("pantry.list")
    }

    /// Foods the household's recipes use that the pantry doesn't cover, most used first.
    func pantrySuggestions() async throws -> [PantrySuggestion] {
        try await client.query("pantry.suggestions")
    }

    /// Keeps a typed food, which the server reads into a catalogue food.
    func keepInPantry(named name: String) async throws {
        struct Input: Encodable, Sendable { let id: String; let name: String }
        _ = try await client.mutation(
            "pantry.add", input: Input(id: UUID().uuidString.lowercased(), name: name), as: String.self
        )
    }

    /// Keeps a food picked from the catalogue, as picked.
    func keepInPantry(ingredientId: String) async throws {
        struct Input: Encodable, Sendable { let id: String; let ingredientId: String }
        _ = try await client.mutation(
            "pantry.add", input: Input(id: UUID().uuidString.lowercased(), ingredientId: ingredientId), as: String.self
        )
    }

    func removeFromPantry(_ item: PantryItem) async throws {
        struct Input: Encodable, Sendable { let id: String }
        _ = try await client.mutation("pantry.remove", input: Input(id: item.id), as: String.self)
    }
}

// MARK: Household

nonisolated extension NorishAPI {
    func household() async throws -> HouseholdInfo {
        try await client.query("households.get")
    }

    func createHousehold(named name: String) async throws {
        struct Input: Encodable, Sendable { let name: String }
        _ = try await client.mutation("households.create", input: Input(name: name), as: Ignored.self)
    }

    func joinHousehold(code: String) async throws {
        struct Input: Encodable, Sendable { let code: String }
        _ = try await client.mutation("households.join", input: Input(code: code), as: Ignored.self)
    }

    func leave(_ household: HouseholdInfo.Household) async throws {
        struct Input: Encodable, Sendable { let householdId: String; let version: Int }
        _ = try await client.mutation(
            "households.leave", input: Input(householdId: household.id, version: household.version), as: Ignored.self
        )
    }

    func remove(_ member: HouseholdInfo.Member, from household: HouseholdInfo.Household) async throws {
        struct Input: Encodable, Sendable { let householdId: String; let userId: String; let version: Int }
        _ = try await client.mutation(
            "households.kick",
            input: Input(householdId: household.id, userId: member.id, version: household.version),
            as: Ignored.self
        )
    }

    func newJoinCode(for household: HouseholdInfo.Household) async throws {
        struct Input: Encodable, Sendable { let householdId: String; let version: Int }
        _ = try await client.mutation(
            "households.regenerateCode", input: Input(householdId: household.id, version: household.version),
            as: Ignored.self
        )
    }

    func makeAdmin(_ member: HouseholdInfo.Member, of household: HouseholdInfo.Household) async throws {
        struct Input: Encodable, Sendable { let householdId: String; let newAdminId: String; let version: Int }
        _ = try await client.mutation(
            "households.transferAdmin",
            input: Input(householdId: household.id, newAdminId: member.id, version: household.version),
            as: Ignored.self
        )
    }
}

// MARK: Nutrition

nonisolated extension NorishAPI {
    func nutrition(of recipeId: String) async throws -> RecipeNutrition {
        struct Input: Encodable, Sendable { let id: String }
        return try await client.query("recipes.nutrition", input: Input(id: recipeId))
    }
}
