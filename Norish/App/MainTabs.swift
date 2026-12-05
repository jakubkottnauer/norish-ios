import AppIntents
import CoreSpotlight
import SwiftUI
import WidgetKit

/// The system tab bar: on iOS 26 it is Liquid Glass, shrinks while scrolling, and gives Search
/// its own round button. Where there is room (iPad, the open iPhone Duo) it becomes a sidebar,
/// which also lists cookbooks and the pantry; on a phone those are a tap inside Recipes and
/// Groceries instead.
struct MainTabs: View {
    enum TabID: Hashable { case recipes, groceries, plan, search, cookbooks, pantry }

    @State private var selection = TabID.recipes
    @State private var library: LibraryModel
    @State private var groceries: GroceriesModel
    @State private var plan: PlanModel
    @State private var pantry: PantryModel
    @State private var chrome = ChromeState()
    @State private var imports: ImportModel
    @State private var reminders: RemindersSync
    @State private var timers = TimerCenter()
    @State private var live: LiveSync?
    private let route = AppRoute.shared
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var sizeClass

    init(api: NorishAPI) {
        let library = LibraryModel(api: api)
        let groceries = GroceriesModel(api: api)
        let plan = PlanModel(api: api)
        let pantry = PantryModel(api: api)
        _pantry = State(initialValue: pantry)
        _library = State(initialValue: library)
        _groceries = State(initialValue: groceries)
        _plan = State(initialValue: plan)
        _imports = State(initialValue: ImportModel(api: RecipeImportAPI(client: api.client), library: library))
        _reminders = State(initialValue: RemindersSync(groceries: groceries, server: api.client.server))
        if let credential = api.client.credential {
            _live = State(initialValue: LiveSync(
                server: api.client.server, credential: credential,
                library: library, groceries: groceries, plan: plan, pantry: pantry
            ))
        }
        #if DEBUG
        if let tab = DebugLaunch.tab { _selection = State(initialValue: tab) }
        #endif
    }

    var body: some View {
        TabView(selection: $selection) {
            Tab("Recipes", systemImage: "book.pages", value: TabID.recipes) {
                RecipesScreen()
            }
            Tab("Groceries", systemImage: "basket", value: TabID.groceries) {
                GroceriesScreen()
            }
            .badge(groceries.remainingCount)
            Tab("Plan", systemImage: "calendar", value: TabID.plan) {
                PlanScreen()
            }
            // Only where there's a sidebar: a phone's tab bar keeps its four tabs and Search.
            if sizeClass == .regular {
                TabSection("Kitchen") {
                    Tab("Cookbooks", systemImage: "books.vertical", value: TabID.cookbooks) {
                        NavigationStack {
                            CookbooksScreen()
                                .tabRoot()
                                .recipeDestinations()
                        }
                    }
                    Tab("Pantry", systemImage: "cabinet", value: TabID.pantry) {
                        NavigationStack { PantryScreen().tabRoot() }
                    }
                }
            }
            Tab(value: TabID.search, role: .search) {
                SearchScreen()
            }
        }
        .tabViewStyle(.sidebarAdaptable)
        .tabBarMinimizeBehavior(.onScrollDown)
        .tabViewBottomAccessory(isEnabled: plan.tonight != nil && !chrome.recipeOpen) {
            TonightAccessory(item: plan.tonight)
        }
        .environment(library)
        .environment(groceries)
        .environment(plan)
        .environment(pantry)
        .environment(chrome)
        .environment(imports)
        .environment(reminders)
        .environment(timers)
        .task { await plan.loadWeek() }
        .task { await groceries.load() }
        #if DEBUG
        .task {
            if let minutes = DebugLaunch.timerMinutes {
                timers.start(minutes: minutes, label: "Step 4", recipe: "Lemon garlic pasta")
            }
        }
        #endif
        .onChange(of: groceries.items) { reminders.schedule() }
        .onChange(of: library.recipes) { _, recipes in
            RecipeSpotlight.index(recipes)
            NorishShortcuts.updateAppShortcutParameters()
        }
        // A window that narrows (split view, the iPhone Duo folding) loses the sidebar-only tabs.
        .onChange(of: sizeClass) { _, size in
            if size == .compact, [.cookbooks, .pantry].contains(selection) { selection = .recipes }
        }
        .onOpenURL { route.open($0) }
        .onContinueUserActivity(CSSearchableItemActionType) { route.open($0) }
        .onChange(of: route.tab, initial: true) { _, tab in
            if let tab {
                selection = tab
                route.tab = nil
            }
        }
        // Live while the app is on screen; in the background the socket closes, and coming back
        // resumes each subscription where it left off.
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active {
                live?.start()
                reminders.schedule()
                timers.markFinished()
            } else if phase == .background {
                live?.stop()
                // The widgets show the list and the plan as the app last saw them.
                WidgetCenter.shared.reloadAllTimelines()
                if reminders.isEnabled { BackgroundRefresh.schedule() }
            }
        }
    }
}

/// What the tab bar's chrome should make room for: an open recipe hides the accessory, as it
/// hides the tab bar, so nothing floats under its cook button.
///
/// Each open recipe screen is kept by its own token rather than counted: an interrupted back
/// swipe or zoom dismissal can deliver an extra `onAppear` without its `onDisappear`, and a
/// counter that drifts would hide the accessory for good.
@Observable
final class ChromeState {
    private var openRecipes: Set<UUID> = []

    var recipeOpen: Bool { !openRecipes.isEmpty }

    func opened(_ token: UUID) { openRecipes.insert(token) }
    func closed(_ token: UUID) { openRecipes.remove(token) }
    /// A tab's root is on screen again, so nothing pushed on it is open any more.
    func backAtRoot() { openRecipes.removeAll() }
}

extension View {
    /// For the root of a tab's navigation stack: it alone says whether the tab bar shows. A
    /// `.hidden` set on the recipe screen itself could outlive the screen after an interactive
    /// dismissal, leaving the tab bar gone until the app restarted.
    func tabRoot() -> some View { modifier(TabRoot()) }
}

private struct TabRoot: ViewModifier {
    @Environment(ChromeState.self) private var chrome
    @Environment(\.horizontalSizeClass) private var sizeClass

    func body(content: Content) -> some View {
        content
            // A phone gives an open recipe the whole screen; a sidebar stays, to move between recipes.
            .toolbarVisibility(chrome.recipeOpen && sizeClass == .compact ? .hidden : .visible, for: .tabBar)
            .onAppear { chrome.backAtRoot() }
    }
}

extension View {
    /// Where a recipe, a cookbook or the cookbooks lead, for any stack that shows them.
    func recipeDestinations() -> some View {
        navigationDestination(for: RecipeSummary.self) { RecipeDetailView(id: $0.id, preview: $0) }
            .navigationDestination(for: RecipeLink.self) { RecipeDetailView(id: $0.id, preview: nil) }
            .navigationDestination(for: CookbookRoute.self) { route in
                switch route {
                case .all: CookbooksScreen()
                case .one(let cookbook): CookbookScreen(cookbook: cookbook)
                }
            }
    }
}
