import SwiftUI

/// The system tab bar: on iOS 26 it is Liquid Glass, shrinks while scrolling, and gives Search
/// its own round button.
struct MainTabs: View {
    enum TabID: Hashable { case recipes, groceries, plan, search }

    @State private var selection = TabID.recipes
    @State private var library: LibraryModel
    @State private var groceries: GroceriesModel
    @State private var plan: PlanModel
    @State private var chrome = ChromeState()

    init(api: NorishAPI) {
        _library = State(initialValue: LibraryModel(api: api))
        _groceries = State(initialValue: GroceriesModel(api: api))
        _plan = State(initialValue: PlanModel(api: api))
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
            Tab(value: TabID.search, role: .search) {
                SearchScreen()
            }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        .tabViewBottomAccessory(isEnabled: plan.tonight != nil && chrome.recipesOpen == 0) {
            TonightAccessory(item: plan.tonight)
        }
        .environment(library)
        .environment(groceries)
        .environment(plan)
        .environment(chrome)
        .task { await plan.loadWeek() }
        .task { await groceries.load() }
    }
}

/// What the tab bar's chrome should make room for: an open recipe hides the accessory, as it
/// hides the tab bar, so nothing floats under its cook button.
@Observable
final class ChromeState {
    var recipesOpen = 0
}
