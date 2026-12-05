import AppIntents
import Foundation
import WidgetKit

/// Siri, Shortcuts and Spotlight actions. Adding to the groceries and asking what's planned work
/// without opening the app; the others open it where asked.
struct NorishShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: AddToGroceriesIntent(),
            phrases: [
                "Add to my groceries in \(.applicationName)",
                "Add to the \(.applicationName) grocery list",
            ],
            shortTitle: "Add to Groceries",
            systemImageName: "cart.badge.plus"
        )
        AppShortcut(
            intent: TodaysMealsIntent(),
            phrases: [
                "What's for dinner in \(.applicationName)",
                "What's on the \(.applicationName) plan today",
            ],
            shortTitle: "Today's Meals",
            systemImageName: "fork.knife"
        )
        AppShortcut(
            intent: OpenRecipeIntent(),
            phrases: [
                "Open \(\.$recipe) in \(.applicationName)",
                "Cook \(\.$recipe) with \(.applicationName)",
            ],
            shortTitle: "Open Recipe",
            systemImageName: "book.pages"
        )
        AppShortcut(
            intent: OpenGroceriesIntent(),
            phrases: ["Show my \(.applicationName) groceries", "Open groceries in \(.applicationName)"],
            shortTitle: "Groceries",
            systemImageName: "basket"
        )
    }
}

/// The API as the stored sign-in allows, for actions that run without the app on screen.
enum ShortcutAPI {
    struct SignedOut: LocalizedError {
        var errorDescription: String? { String(localized: "Sign in to Norish first.") }
    }

    static func make() throws -> NorishAPI {
        guard let signIn = SignInStore.load() else { throw SignedOut() }
        return NorishAPI(client: TRPCClient(server: signIn.server, credential: signIn.credential))
    }
}

struct AddToGroceriesIntent: AppIntent {
    static let title: LocalizedStringResource = "Add to Groceries"
    static let description = IntentDescription("Puts something on the household's grocery list, like “2 lemons”.")

    @Parameter(title: "Item", requestValueDialog: "What should go on the list?")
    var item: String

    static var parameterSummary: some ParameterSummary { Summary("Add \(\.$item) to groceries") }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let text = item.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw $item.needsValueError() }
        let api = try ShortcutAPI.make()
        _ = try await api.createGroceries([.init(name: text)])
        // The groceries widget shows the list; it should show this line too.
        WidgetCenter.shared.reloadAllTimelines()
        return .result(dialog: "Added \(text) to your groceries.")
    }
}

struct TodaysMealsIntent: AppIntent {
    static let title: LocalizedStringResource = "Today's Meals"
    static let description = IntentDescription("Says what the household's meal plan has for today.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog & ReturnsValue<[String]> {
        let api = try ShortcutAPI.make()
        let items = try await api.plannedItems(from: .now, to: .now).sorted { $0.slot < $1.slot }
        guard !items.isEmpty else {
            return .result(value: [], dialog: "Nothing's planned for today.")
        }
        let lines = items.map { "\(String(localized: $0.slot.label)): \($0.displayTitle)" }
        return .result(value: items.map(\.displayTitle), dialog: "\(lines.joined(separator: ". "))")
    }
}

struct OpenRecipeIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Recipe"
    static let description = IntentDescription("Opens one of your recipes in Norish.")
    static let supportedModes: IntentModes = .foreground

    @Parameter(title: "Recipe")
    var recipe: RecipeEntity

    @MainActor
    func perform() async throws -> some IntentResult {
        AppRoute.shared.openRecipe(recipe.id)
        return .result()
    }
}

struct OpenGroceriesIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Groceries"
    static let supportedModes: IntentModes = .foreground

    @MainActor
    func perform() async throws -> some IntentResult {
        AppRoute.shared.tab = .groceries
        return .result()
    }
}

struct OpenPlanIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Meal Plan"
    static let supportedModes: IntentModes = .foreground

    @MainActor
    func perform() async throws -> some IntentResult {
        AppRoute.shared.tab = .plan
        return .result()
    }
}

struct RecipeEntity: AppEntity, Identifiable {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Recipe"
    static let defaultQuery = RecipeQuery()

    let id: String
    let name: String

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct RecipeQuery: EntityStringQuery {
    @MainActor
    func entities(for identifiers: [String]) async throws -> [RecipeEntity] {
        let api = try ShortcutAPI.make()
        // Side by side rather than one after another; a recipe that is gone is left out, but
        // when none could be read (offline) that is the answer, not "not found".
        var found: [String: RecipeEntity] = [:]
        var failure: Error?
        await withTaskGroup(of: Swift.Result<RecipeEntity, any Error>.self) { group in
            for id in identifiers {
                group.addTask {
                    do {
                        let recipe = try await api.recipe(id: id)
                        return .success(RecipeEntity(id: recipe.id, name: recipe.name))
                    } catch {
                        return .failure(error)
                    }
                }
            }
            for await result in group {
                switch result {
                case .success(let entity): found[entity.id] = entity
                case .failure(let error): failure = error
                }
            }
        }
        if found.isEmpty, let failure, !identifiers.isEmpty,
           !{ if case APIError.server(let code, _, _) = failure { code == "NOT_FOUND" } else { false } }() {
            throw failure
        }
        return identifiers.compactMap { found[$0] }
    }

    @MainActor
    func entities(matching string: String) async throws -> [RecipeEntity] {
        let page = try await ShortcutAPI.make().recipes(search: string, limit: 20)
        return page.recipes.map { RecipeEntity(id: $0.id, name: $0.name) }
    }

    @MainActor
    func suggestedEntities() async throws -> [RecipeEntity] {
        let page = try await ShortcutAPI.make().recipes(limit: 30)
        return page.recipes.map { RecipeEntity(id: $0.id, name: $0.name) }
    }
}
