import Foundation
import Testing
@testable import Norish

@MainActor
struct RoutingTests {
    @Test func linksOpenTheirTabOrRecipe() {
        let route = AppRoute()
        route.open(URL(string: "norish://groceries")!)
        #expect(route.tab == .groceries)
        route.open(URL(string: "norish://plan")!)
        #expect(route.tab == .plan)
        route.open(AppRoute.url(recipe: "abc-123"))
        #expect(route.tab == .recipes)
        #expect(route.recipeId == "abc-123")
    }

    @Test func otherLinksAreIgnored() {
        let route = AppRoute()
        route.open(URL(string: "https://example.com/groceries")!)
        route.open(URL(string: "norish://settings")!)
        route.open(URL(string: "norish://recipe")!)
        #expect(route.tab == nil)
        #expect(route.recipeId == nil)
    }

    @Test func aTimerStateWithoutDoneDecodesAsRunning() throws {
        let state = try JSONDecoder().decode(CookTimerAttributes.ContentState.self, from: Data(#"{"ends":0}"#.utf8))
        #expect(state.done == false)
        #expect(state.ends == Date(timeIntervalSinceReferenceDate: 0))
        let done = CookTimerAttributes.ContentState(ends: .now, done: true)
        let back = try JSONDecoder().decode(CookTimerAttributes.ContentState.self, from: JSONEncoder().encode(done))
        #expect(back == done)
    }
}
