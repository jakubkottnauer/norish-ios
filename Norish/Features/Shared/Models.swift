import Foundation
import Observation

/// Where a screen's data stands: nothing yet, loaded, or failed with something to show.
enum LoadState: Equatable {
    case idle, loading, loaded, failed(String)
}

/// How the library is narrowed and ordered: a category, tags, a time and a rating limit.
struct RecipeFilter: Equatable, Sendable {
    enum Sort: String, CaseIterable, Identifiable, Sendable {
        case dateDesc, dateAsc, titleAsc, titleDesc
        var id: Self { self }
        var label: LocalizedStringResource {
            switch self {
            case .dateDesc: "Newest first"
            case .dateAsc: "Oldest first"
            case .titleAsc: "A to Z"
            case .titleDesc: "Z to A"
            }
        }
    }

    var category: String?
    var tags: Set<String> = []
    var sort = Sort.dateDesc
    var maxMinutes: Int?
    var minRating: Int?
    var favoritesOnly = false
    /// Only what the pantry covers every food of.
    var pantryOnly = false

    /// Narrowing beyond the chips (category, favourites), which show themselves.
    var refinements: Int {
        tags.count + (maxMinutes == nil ? 0 : 1) + (minRating == nil ? 0 : 1) + (pantryOnly ? 1 : 0)
    }
    var isNarrowed: Bool { category != nil || favoritesOnly || refinements > 0 }
}

@Observable
final class LibraryModel {
    let api: NorishAPI
    private(set) var recipes: [RecipeSummary] = []
    /// What to browse by, from the server.
    private(set) var categories: [NorishAPI.Discover.Category] = []
    private(set) var popularTags: [String] = []
    var filter = RecipeFilter() {
        didSet { if filter != oldValue { Task { await load() } } }
    }
    private(set) var total = 0
    private(set) var state = LoadState.idle
    private var nextCursor: Int?
    private var isLoadingMore = false
    /// Bumped when another device changes a recipe, so an open recipe knows to read itself again.
    private(set) var revisions: [String: Int] = [:]
    /// The recipes this member has hearted.
    private(set) var favorites: Set<String> = []

    init(api: NorishAPI) { self.api = api }

    func isFavorite(_ id: String) -> Bool { favorites.contains(id) }

    /// Hearts or un-hearts at once; puts it back if the server says no.
    func toggleFavorite(_ id: String) async {
        let now = !favorites.contains(id)
        if now { favorites.insert(id) } else { favorites.remove(id) }
        do {
            try await api.setFavorite(id, now)
            if filter.favoritesOnly { await load() }
        } catch {
            if now { favorites.remove(id) } else { favorites.insert(id) }
        }
    }

    func revision(of id: String) -> Int { revisions[id, default: 0] }
    func recipeChanged(_ id: String) { revisions[id, default: 0] += 1 }

    func load() async {
        if recipes.isEmpty { state = .loading }
        let filter = self.filter
        async let discover = try? api.discover()
        async let favorites = try? api.favoriteIDs()
        if let discover = await discover {
            categories = discover.categories
            popularTags = discover.tags
        }
        if let favorites = await favorites { self.favorites = favorites }
        do {
            let page = try await api.recipes(filter: filter)
            // A newer filter is loading its own page.
            guard filter == self.filter else { return }
            recipes = page.recipes
            total = page.total
            nextCursor = page.nextCursor
            state = .loaded
        } catch is CancellationError {
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    /// Reads the next page once the last cards come into view.
    func loadMore(after recipe: RecipeSummary) async {
        guard let cursor = nextCursor, !isLoadingMore, recipe.id == recipes.last?.id else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        if let page = try? await api.recipes(filter: filter, cursor: cursor) {
            recipes.append(contentsOf: page.recipes.filter { new in !recipes.contains { $0.id == new.id } })
            nextCursor = page.nextCursor
        }
    }
}

@Observable
final class GroceriesModel {
    let api: NorishAPI
    private(set) var items: [Grocery] = []
    private(set) var recipeMap: [String: GroceryList.RecipeRef] = [:]
    private(set) var recurring: [String: RecurringGrocery] = [:]
    private(set) var stores: [Store] = []
    private(set) var state = LoadState.idle

    init(api: NorishAPI) { self.api = api }

    var remainingCount: Int { items.lazy.filter { !$0.isDone }.count }
    var open: [Grocery] { items.filter { !$0.isDone }.sorted { $0.sortOrder < $1.sortOrder } }
    var done: [Grocery] { items.filter(\.isDone) }

    func recipeName(for grocery: Grocery) -> String? {
        grocery.recipeIngredientId.flatMap { recipeMap[$0]?.recipeName }
    }

    func load() async {
        if items.isEmpty { state = .loading }
        do {
            async let list = api.groceries()
            async let stores = api.stores()
            let result = try await list
            items = result.groceries
            recipeMap = result.recipeMap
            recurring = Dictionary(result.recurringGroceries.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            self.stores = (try? await stores) ?? []
            state = .loaded
        } catch is CancellationError {
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    /// Ticks a line off at once and tells the server; a refusal or a stale row reads the list again.
    /// Says whether the server took the change.
    @discardableResult
    func toggle(_ grocery: Grocery) async -> Bool {
        guard let index = items.firstIndex(where: { $0.id == grocery.id }) else { return false }
        items[index].isDone.toggle()
        let done = items[index].isDone
        do {
            let result = try await api.setDone([grocery], done: done)
            if result.stale == true {
                await load()
                return false
            } else if let index = items.firstIndex(where: { $0.id == grocery.id }) {
                items[index].version += 1
            }
            return true
        } catch {
            await load()
            return false
        }
    }

    /// Rows another device created or changed. A row older than the one held is an echo of a
    /// change already applied here, and is ignored.
    func merge(_ rows: [Grocery]) {
        for row in rows {
            if let index = items.firstIndex(where: { $0.id == row.id }) {
                if row.version >= items[index].version { items[index] = row }
            } else {
                items.append(row)
            }
        }
    }

    func remove(ids: Set<String>) {
        items.removeAll { ids.contains($0.id) }
    }

    func delete(_ groceries: [Grocery]) async {
        let ids = Set(groceries.map(\.id))
        items.removeAll { ids.contains($0.id) }
        do { _ = try await api.delete(groceries) } catch { await load() }
    }

    /// Sets a line done or not, whatever it is now; nothing to do when it already is.
    /// Says whether the line ends up so.
    func setDone(_ grocery: Grocery, _ done: Bool) async -> Bool {
        guard let current = items.first(where: { $0.id == grocery.id }) else { return false }
        if current.isDone == done { return true }
        return await toggle(current)
    }

    /// Adds a line by its text, and says which groceries it became.
    func create(named name: String) async throws -> [String] {
        try await api.createGroceries([.init(name: name)])
    }

    func clearDone() async {
        await delete(done)
    }

    func recurrence(of grocery: Grocery) -> RecurringGrocery? {
        grocery.recurringGroceryId.flatMap { recurring[$0] }
    }

    /// Open lines grouped by the store they're filed under, in the household's store order;
    /// lines in no store come last.
    var openByStore: [(store: Store?, items: [Grocery])] {
        let open = self.open
        var groups: [(Store?, [Grocery])] = stores
            .sorted { ($0.sortOrder ?? 0) < ($1.sortOrder ?? 0) }
            .map { store in (store, open.filter { $0.storeId == store.id }) }
            .filter { !$0.1.isEmpty }
        let known = Set(stores.map(\.id))
        let loose = open.filter { $0.storeId.map { !known.contains($0) } ?? true }
        if !loose.isEmpty || groups.isEmpty { groups.append((nil, loose)) }
        return groups
    }

    func tickAll(_ groceries: [Grocery]) async {
        let ids = Set(groceries.map(\.id))
        for index in items.indices where ids.contains(items[index].id) { items[index].isDone = true }
        _ = try? await api.setDone(groceries, done: true)
        await load()
    }

    /// Saves an edit: the text, the store and how often it repeats, each only if it changed.
    func save(_ grocery: Grocery, raw: String, storeId: String?, repeats: Repeat?) async throws {
        let raw = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let current = recurrence(of: grocery)
        defer { Task { await load() } }
        switch (current, repeats) {
        case (nil, nil):
            if raw != grocery.raw || storeId != grocery.storeId {
                _ = try await api.update(grocery, raw: raw, storeId: storeId)
            }
        case (nil, let repeats?):
            // A repeating line is a new kind of row: make it, then drop the one-off.
            try await api.createRecurring(raw: raw, repeats: repeats, storeId: storeId)
            _ = try await api.delete([grocery])
        case (let current?, nil):
            try await api.detachRecurring(current, of: grocery, raw: raw, storeId: storeId)
        case (let current?, let repeats?):
            if raw != grocery.raw || storeId != grocery.storeId {
                _ = try await api.update(grocery, raw: raw, storeId: storeId)
                await load()
            }
            if repeats != current.repeats, let fresh = items.first(where: { $0.id == grocery.id }),
               let recurring = recurrence(of: fresh) {
                try await api.updateRecurring(recurring, of: fresh, repeats: repeats)
            }
        }
    }

    func add(_ text: String) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        do {
            try await api.addGroceries([.init(name: trimmed)])
        } catch {
            state = .failed(error.localizedDescription)
        }
        await load()
    }

    /// Puts a recipe's ingredient lines (not its headings) on the list, scaled to the servings
    /// chosen; only the lines in `only` when it is given.
    func add(_ recipe: Recipe, scale: Double, only: Set<String>? = nil) async throws {
        let lines = recipe.orderedIngredients
            .filter { $0.heading == nil && (only?.contains($0.id) ?? true) }
            .map {
            NorishAPI.NewGrocery(
                name: $0.ingredientName,
                unit: $0.unit?.isEmpty == false ? $0.unit : nil,
                amount: $0.amount.map { $0 * scale },
                recipeIngredientId: $0.id
            )
        }
        try await api.addGroceries(lines)
        await load()
    }
}

/// The foods the household keeps at home, and what its recipes suggest keeping.
@Observable
final class PantryModel {
    let api: NorishAPI
    private(set) var items: [PantryItem] = []
    private(set) var suggestions: [PantrySuggestion] = []
    private(set) var state = LoadState.idle

    init(api: NorishAPI) { self.api = api }

    /// By the name the reader reads them in.
    var sorted: [PantryItem] {
        items.sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
    }

    func load() async {
        if items.isEmpty { state = .loading }
        do {
            async let list = api.pantry()
            async let suggested = api.pantrySuggestions()
            items = try await list
            suggestions = (try? await suggested) ?? suggestions
            state = .loaded
        } catch is CancellationError {
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    /// The kept food that covers a recipe line, if one does.
    func covering(_ line: RecipeIngredient) -> PantryItem? {
        items.first { $0.covers(ingredientId: line.ingredientId, name: line.ingredientName) }
    }

    func keep(named name: String) async throws {
        try await api.keepInPantry(named: name)
        await load()
    }

    func keep(_ suggestion: PantrySuggestion) async throws {
        suggestions.removeAll { $0.id == suggestion.id }
        try await api.keepInPantry(ingredientId: suggestion.ingredientId)
        await load()
    }

    func remove(_ item: PantryItem) async {
        items.removeAll { $0.id == item.id }
        try? await api.removeFromPantry(item)
        await load()
    }
}

@Observable
final class PlanModel {
    let api: NorishAPI
    private(set) var items: [PlannedItem] = []
    private(set) var state = LoadState.idle
    private(set) var days: [Date] = []

    init(api: NorishAPI) { self.api = api }

    /// Tonight's dinner, else the next recipe planned today: what the tab bar's accessory offers.
    var tonight: PlannedItem? {
        let today = DayKey.string(.now)
        let todays = items.filter { $0.date == today && $0.isRecipe }.sorted { $0.slot < $1.slot }
        return todays.first { $0.slot == .dinner } ?? todays.last
    }

    func items(on day: Date) -> [PlannedItem] {
        let key = DayKey.string(day)
        return items.filter { $0.date == key }.sorted { ($0.slot, $0.sortOrder) < ($1.slot, $1.sortOrder) }
    }

    /// The last thing the plan couldn't do, shown until the next change.
    var problem: String?

    func add(recipeId: String?, title: String? = nil, on day: Date, slot: PlannedItem.Slot) async {
        await change { try await $0.plan(recipeId: recipeId, title: title, on: day, slot: slot) }
    }

    func move(_ item: PlannedItem, to day: Date, slot: PlannedItem.Slot) async {
        guard DayKey.string(day) != item.date || slot != item.slot else { return }
        await change { try await $0.move(item, to: day, slot: slot) }
    }

    func rename(_ item: PlannedItem, to title: String) async {
        await change { try await $0.rename(item, to: title) }
    }

    func remove(_ item: PlannedItem) async {
        items.removeAll { $0.id == item.id }
        await change { try await $0.remove(item) }
    }

    /// Writes, then reads the plan again: the server orders the slot and bumps versions.
    private func change(_ write: (NorishAPI) async throws -> Void) async {
        problem = nil
        do {
            try await write(api)
        } catch {
            problem = error.localizedDescription
        }
        await loadWeek()
    }

    /// Today and the thirteen days after it.
    func loadWeek() async {
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: .now)
        days = (0..<14).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
        if items.isEmpty { state = .loading }
        do {
            items = try await api.plannedItems(from: days.first!, to: days.last!)
            state = .loaded
        } catch is CancellationError {
        } catch {
            state = .failed(error.localizedDescription)
        }
    }
}
