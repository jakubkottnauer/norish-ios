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
    /// A burst of changes (clearing four refinements at once) reads one page, not one each.
    var filter = RecipeFilter() {
        didSet {
            guard filter != oldValue else { return }
            filterLoad?.cancel()
            filterLoad = Task { [weak self] in
                guard !Task.isCancelled else { return }
                await self?.load(listOnly: true)
            }
        }
    }
    @ObservationIgnored private var filterLoad: Task<Void, Never>?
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

    /// Reads the library again. A refresh of the same filter reads as many recipes as are
    /// already shown, so a reader scrolled down several pages keeps their place; a new filter
    /// starts from its first page. `listOnly` skips the categories and favourites, which a
    /// filter does not change.
    func load(listOnly: Bool = false) async {
        if recipes.isEmpty { state = .loading }
        let filter = self.filter
        let sameFilter = filter == loadedFilter
        let limit = sameFilter ? min(200, max(Self.pageSize, recipes.count)) : Self.pageSize
        async let discover = listOnly ? nil : try? api.discover()
        async let favorites = listOnly ? nil : try? api.favoriteIDs()
        do {
            let page = try await api.recipes(filter: filter, limit: limit)
            if let discover = await discover {
                categories = discover.categories
                popularTags = discover.tags
            }
            if let favorites = await favorites { self.favorites = favorites }
            // A newer filter is loading its own page.
            guard filter == self.filter else { return }
            recipes = page.recipes
            total = page.total
            nextCursor = page.nextCursor
            loadedFilter = filter
            state = .loaded
        } catch is CancellationError {
            if recipes.isEmpty { state = .idle }
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    private static let pageSize = 40
    /// The filter `recipes` were read with.
    @ObservationIgnored private var loadedFilter: RecipeFilter?

    /// Reads the next page once the last cards come into view.
    func loadMore(after recipe: RecipeSummary) async {
        guard let cursor = nextCursor, !isLoadingMore, recipe.id == recipes.last?.id else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        let filter = self.filter
        guard let page = try? await api.recipes(filter: filter, cursor: cursor),
              // The filter changed while this page loaded: it belongs to the old list.
              filter == self.filter, filter == loadedFilter, cursor == nextCursor else { return }
        let held = Set(recipes.map(\.id))
        recipes.append(contentsOf: page.recipes.filter { !held.contains($0.id) })
        nextCursor = page.nextCursor
    }
}

@Observable
final class GroceriesModel {
    let api: NorishAPI
    private(set) var items: [Grocery] = [] {
        didSet { regroup() }
    }
    private(set) var recipeMap: [String: GroceryList.RecipeRef] = [:]
    private(set) var recurring: [String: RecurringGrocery] = [:]
    private(set) var stores: [Store] = [] {
        didSet { regroup() }
    }
    private(set) var state = LoadState.idle

    init(api: NorishAPI) { self.api = api }

    // Worked out once per change rather than on every read: the list's body reads them many times.
    private(set) var open: [Grocery] = []
    private(set) var done: [Grocery] = []
    /// Open lines grouped by the store they're filed under, in the household's store order;
    /// lines in no store come last.
    private(set) var openByStore: [(store: Store?, items: [Grocery])] = [(nil, [])]

    var remainingCount: Int { open.count }

    private func regroup() {
        let open = items.filter { !$0.isDone }.sorted { $0.sortOrder < $1.sortOrder }
        self.open = open
        done = items.filter(\.isDone)
        let byStore = Dictionary(grouping: open, by: \.storeId)
        var groups: [(store: Store?, items: [Grocery])] = stores
            .sorted { ($0.sortOrder ?? 0) < ($1.sortOrder ?? 0) }
            .compactMap { store in byStore[store.id].map { (store, $0) } }
        let known = Set(stores.map(\.id))
        let loose = open.filter { $0.storeId.map { !known.contains($0) } ?? true }
        if !loose.isEmpty || groups.isEmpty { groups.append((nil, loose)) }
        openByStore = groups
    }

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
            if items.isEmpty { state = .idle }
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    /// Ticks a line off at once and tells the server; a refusal or a stale row reads the list again.
    /// Says whether the server took the change.
    @discardableResult
    func toggle(_ grocery: Grocery) async -> Bool {
        guard let index = items.firstIndex(where: { $0.id == grocery.id }) else { return false }
        // The row as held, whose version the server checks (the caller's copy may be older).
        let sent = items[index]
        items[index].isDone.toggle()
        let done = items[index].isDone
        do {
            let result = try await api.setDone([sent], done: done)
            if result.stale == true {
                await load()
                return false
            } else if let index = items.firstIndex(where: { $0.id == grocery.id }), items[index].version == sent.version {
                // The server bumped the version once. Its realtime echo may have come first and
                // already brought the new row; bumping again would make the next write stale.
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

    /// Removes lines at once and tells the server; says whether the server took it.
    @discardableResult
    func delete(_ groceries: [Grocery]) async -> Bool {
        let ids = Set(groceries.map(\.id))
        // The rows as held, with the versions the server checks.
        let rows = items.filter { ids.contains($0.id) }
        items.removeAll { ids.contains($0.id) }
        do {
            let result = try await api.delete(rows.isEmpty ? groceries : rows)
            if result.stale == true { await load() }
            return true
        } catch {
            await load()
            return false
        }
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

    func tickAll(_ groceries: [Grocery]) async {
        let ids = Set(groceries.map(\.id))
        let rows = items.filter { ids.contains($0.id) }
        for index in items.indices where ids.contains(items[index].id) { items[index].isDone = true }
        _ = try? await api.setDone(rows, done: true)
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

    /// Adds a line by its text; throws if the server refused it, so the text can be given back.
    func add(_ text: String) async throws {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        try await api.addGroceries([.init(name: trimmed)])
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
    private(set) var items: [PantryItem] = [] {
        didSet {
            sorted = items.sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
        }
    }
    private(set) var suggestions: [PantrySuggestion] = []
    private(set) var state = LoadState.idle

    init(api: NorishAPI) { self.api = api }

    /// By the name the reader reads them in, sorted once per change.
    private(set) var sorted: [PantryItem] = []

    func load() async {
        if items.isEmpty { state = .loading }
        do {
            async let list = api.pantry()
            async let suggested = api.pantrySuggestions()
            items = try await list
            suggestions = (try? await suggested) ?? suggestions
            state = .loaded
        } catch is CancellationError {
            if items.isEmpty { state = .idle }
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
    private(set) var items: [PlannedItem] = [] {
        didSet {
            byDay = Dictionary(grouping: items, by: \.date)
                .mapValues { $0.sorted { ($0.slot, $0.sortOrder) < ($1.slot, $1.sortOrder) } }
        }
    }
    private(set) var state = LoadState.idle
    private(set) var days: [Date] = []
    /// Each day's items in slot order, by day key, grouped once per change.
    private var byDay: [String: [PlannedItem]] = [:]

    init(api: NorishAPI) { self.api = api }

    /// Tonight's dinner, else the next recipe planned today: what the tab bar's accessory offers.
    var tonight: PlannedItem? {
        let today = DayKey.string(.now)
        let todays = (byDay[today] ?? []).filter(\.isRecipe)
        return todays.first { $0.slot == .dinner } ?? todays.last
    }

    func items(on day: Date) -> [PlannedItem] {
        byDay[DayKey.string(day)] ?? []
    }

    /// The days shown began before today: the app was left open past midnight.
    var isOutOfDate: Bool {
        days.first.map { $0 < Calendar.current.startOfDay(for: .now) } ?? false
    }

    /// The last thing the plan couldn't do, shown until the next change.
    var problem: String?

    /// Says whether it was planned; what went wrong is in `problem`.
    @discardableResult
    func add(recipeId: String?, title: String? = nil, on day: Date, slot: PlannedItem.Slot) async -> Bool {
        await change { try await $0.plan(recipeId: recipeId, title: title, on: day, slot: slot) }
    }

    func move(_ item: PlannedItem, to day: Date, slot: PlannedItem.Slot) async {
        guard DayKey.string(day) != item.date || slot != item.slot else { return }
        await change { try await $0.move(item, to: day, slot: slot) }
    }

    @discardableResult
    func rename(_ item: PlannedItem, to title: String) async -> Bool {
        await change { try await $0.rename(item, to: title) }
    }

    func remove(_ item: PlannedItem) async {
        items.removeAll { $0.id == item.id }
        await change { try await $0.remove(item) }
    }

    /// Writes, then reads the plan again: the server orders the slot and bumps versions.
    @discardableResult
    private func change(_ write: (NorishAPI) async throws -> Void) async -> Bool {
        problem = nil
        var done = true
        do {
            try await write(api)
        } catch {
            problem = error.localizedDescription
            done = false
        }
        await loadWeek()
        return done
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
            if items.isEmpty { state = .idle }
        } catch {
            state = .failed(error.localizedDescription)
        }
    }
}
