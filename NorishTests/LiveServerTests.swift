import Foundation
import Testing
import UIKit
@testable import Norish

/// Runs against the local dev server (scripts/dev-server.sh up && scripts/seed-recipes.py) and is
/// skipped when none answers at http://localhost:3000.
@MainActor
@Suite(.serialized)
struct LiveServerTests {
    static let server = URL(string: "http://localhost:3000")!

    static var available: Bool {
        get async { (try? await AuthAPI(server: server).health()) != nil }
    }

    /// One sign-in for every live test: Norish rate-limits sign-ins.
    private static var shared: NorishAPI?

    func api() async throws -> NorishAPI {
        if let shared = Self.shared { return shared }
        let script = try String(contentsOf: URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().appending(path: "scripts/dev-server.sh"), encoding: .utf8)
        func value(_ name: String) -> String {
            script.firstMatch(of: try! Regex("\(name)=\"([^\"]+)\""))!.output[1].substring.map(String.init)!
        }
        let cookie = try await AuthAPI(server: Self.server).signIn(email: value("TEST_EMAIL"), password: value("TEST_PASSWORD"))
        let api = NorishAPI(client: TRPCClient(server: Self.server, credential: .sessionCookie(cookie)))
        Self.shared = api
        return api
    }

    @Test func signsInAndReadsRecipes() async throws {
        guard await Self.available else { return }
        let api = try await api()
        #expect(try await api.me().email == "ios-tester@norish.test")
        let page = try await api.recipes()
        #expect(page.total >= 1)
        let recipe = try await api.recipe(id: page.recipes[0].id)
        #expect(!recipe.orderedIngredients.isEmpty)
        #expect(try await api.recipes(search: "curry").recipes.contains { $0.name == "Thai Green Curry" })
    }

    @Test func photoImportUploadIsAccepted() async throws {
        guard await Self.available else { return }
        let api = try await api()
        let imports = RecipeImportAPI(client: api.client)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 64)).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        }
        let photo = try #require(RecipePhotos.jpeg(image))
        // The server queues the photos whether or not its AI can read them; an id back means
        // the multipart body was understood.
        let recipeId = try await imports.start(photos: [photo])
        #expect(UUID(uuidString: recipeId) != nil)
    }

    @Test func groceriesAddToggleAndDelete() async throws {
        guard await Self.available else { return }
        let api = try await api()
        let name = "test item \(UUID().uuidString.prefix(6))"
        try await api.addGroceries([.init(name: name, unit: nil, amount: 2)])
        var line = try #require(try await api.groceries().groceries.first { $0.name == name })
        #expect(line.isDone == false)

        let toggled = try await api.setDone([line], done: true)
        #expect(toggled.stale != true)
        line = try #require(try await api.groceries().groceries.first { $0.id == line.id })
        #expect(line.isDone)

        let stale = try await api.setDone([Grocery(id: line.id, name: name, amount: 2, unit: nil, isDone: true,
                                                   sortOrder: 0, version: 1, storeId: nil)], done: false)
        #expect(stale.stale == true) // an old version is refused, not applied

        _ = try await api.delete([line])
        #expect(try await api.groceries().groceries.contains { $0.id == line.id } == false)
    }

    @Test func readsThePlan() async throws {
        guard await Self.available else { return }
        let api = try await api()
        let items = try await api.plannedItems(from: .now, to: .now.addingTimeInterval(13 * 86_400))
        #expect(items.contains { $0.isRecipe && $0.recipeName != nil })
    }
}
