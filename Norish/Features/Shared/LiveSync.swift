import Foundation
import Observation

/// Keeps the screens current with what the rest of the household does, over `RealtimeClient`.
/// Groceries are merged event by event (by id and row version, as Norish's React client does);
/// recipes, the plan and stores are re-read, coalesced so a burst of events costs one read.
@MainActor
final class LiveSync {
    private let realtime: RealtimeClient
    private let library: LibraryModel
    private let groceries: GroceriesModel
    private let plan: PlanModel
    private let pantry: PantryModel
    private var pending: [String: Task<Void, Never>] = [:]

    var status: RealtimeClient.Status { realtime.status }

    init?(server: URL, credential: Credential, library: LibraryModel, groceries: GroceriesModel, plan: PlanModel, pantry: PantryModel) {
        guard let realtime = RealtimeClient(server: server, credential: credential) else { return nil }
        self.realtime = realtime
        self.library = library
        self.groceries = groceries
        self.plan = plan
        self.pantry = pantry
        subscribeAll()
    }

    func start() { realtime.start() }
    func stop() { realtime.stop() }

    private func subscribeAll() {
        struct Created: Decodable { let groceries: [Grocery] }
        struct Updated: Decodable { let changedGroceries: [Grocery] }
        struct Deleted: Decodable { let groceryIds: [String] }

        realtime.subscribe("groceries.onCreated") { [weak self] event in
            self?.groceriesEvent(event, as: Created.self) { $0.merge($1.groceries) }
        }
        realtime.subscribe("groceries.onUpdated") { [weak self] event in
            self?.groceriesEvent(event, as: Updated.self) { $0.merge($1.changedGroceries) }
        }
        realtime.subscribe("groceries.onDeleted") { [weak self] event in
            self?.groceriesEvent(event, as: Deleted.self) { $0.remove(ids: Set($1.groceryIds)) }
        }
        // Recurring lines, refused writes and stale versions: read the list again.
        for path in ["groceries.onStale", "groceries.onFailed", "groceries.onRecurringCreated",
                     "groceries.onRecurringUpdated", "groceries.onRecurringDeleted",
                     "stores.onCreated", "stores.onUpdated", "stores.onDeleted", "stores.onReordered"] {
            realtime.subscribe(path) { [weak self] _ in self?.refetch("groceries") { await $0.groceries.load() } }
        }

        for path in ["pantry.onAdded", "pantry.onRemoved"] {
            realtime.subscribe(path) { [weak self] _ in self?.refetch("pantry") { await $0.pantry.load() } }
        }

        for path in ["calendar.onItemCreated", "calendar.onItemUpdated", "calendar.onItemDeleted", "calendar.onItemMoved"] {
            realtime.subscribe(path) { [weak self] _ in self?.refetch("plan") { await $0.plan.loadWeek() } }
        }

        struct RecipeIds: Decodable { let ids: [String] }
        struct OneRecipe: Decodable { struct R: Decodable { let id: String }; let recipe: R }
        for path in ["recipes.onCreated", "recipes.onImported", "recipes.onRecipeBatchCreated",
                     "recipes.onDeleted", "recipes.onUpdated", "recipes.onConverted"] {
            realtime.subscribe(path) { [weak self] event in
                guard let self else { return }
                if case .payload(let data) = event {
                    // Tell an open recipe its own row changed, so it reads itself again.
                    if let one = try? JSONDecoder().decode(OneRecipe.self, from: data) {
                        library.recipeChanged(one.recipe.id)
                    } else if let many = try? JSONDecoder().decode(RecipeIds.self, from: data) {
                        many.ids.forEach(library.recipeChanged)
                        // Gone from the library, so from Spotlight too.
                        if path == "recipes.onDeleted" { RecipeSpotlight.forget(many.ids) }
                    }
                }
                refetch("recipes") { await $0.library.load() }
                // The plan shows recipe names and photos.
                if path == "recipes.onUpdated" { refetch("plan") { await $0.plan.loadWeek() } }
            }
        }
    }

    private func groceriesEvent<Payload: Decodable>(
        _ event: RealtimeClient.Event, as _: Payload.Type, apply: (GroceriesModel, Payload) -> Void
    ) {
        switch event {
        case .refetch:
            refetch("groceries") { await $0.groceries.load() }
        case .payload(let data):
            if let payload = try? JSONCoding.decoder.decode(Payload.self, from: data) {
                apply(groceries, payload)
            } else {
                refetch("groceries") { await $0.groceries.load() }
            }
        }
    }

    /// One read per domain for a burst of events (a recipe added to the list sends many).
    private func refetch(_ domain: String, _ read: @escaping (LiveSync) async -> Void) {
        pending[domain]?.cancel()
        pending[domain] = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled, let self else { return }
            self.pending[domain] = nil
            await read(self)
        }
    }
}
