import Testing
@testable import Norish

@MainActor
struct PantryTests {
    private func kept(_ name: String, id: String, ancestors: [String] = [], localeNames: [String: String] = [:]) -> PantryItem {
        PantryItem(id: "p-\(id)", userId: "u", ingredientId: id, name: name, version: 1,
                   ancestorIds: ancestors, localeNames: localeNames)
    }

    private func grocery(_ name: String, food: String?, done: Bool = false) -> Grocery {
        Grocery(id: name, name: name, amount: nil, unit: nil, isDone: done, sortOrder: 0, version: 1,
                storeId: nil, recipeIngredientId: nil, recurringGroceryId: nil, ingredientId: food)
    }

    @Test func aKeptFoodCoversItsKindsParentButNotTheReverse() {
        let redOnion = kept("red onion", id: "red-onion", ancestors: ["onion"])
        let onion = kept("onion", id: "onion")
        #expect(redOnion.covers(ingredientId: "onion", name: "onions"))
        #expect(redOnion.covers(ingredientId: "red-onion", name: "red onion, diced"))
        #expect(!onion.covers(ingredientId: "red-onion", name: "red onion"))
    }

    @Test func aLineTheServerHasNotReadIsMatchedOnItsName() {
        let salt = kept("Salt", id: "salt", localeNames: ["cs": "sůl"])
        #expect(salt.covers(ingredientId: nil, name: " salt "))
        #expect(salt.covers(ingredientId: nil, name: "Sůl"))
        #expect(!salt.covers(ingredientId: nil, name: "salted butter"))
    }

    @Test func onlyTheSameFoodStillToBuyIsOnTheList() {
        let onion = kept("onion", id: "onion")
        #expect(onion.isOnTheList(grocery("onions", food: "onion")))
        #expect(!onion.isOnTheList(grocery("onions", food: "onion", done: true)))
        #expect(!onion.isOnTheList(grocery("red onions", food: "red-onion")))
        #expect(onion.isOnTheList(grocery("Onion", food: nil)))
    }
}
