import Foundation
import Testing
@testable import Norish

@MainActor
struct GroceryTextTests {
    @Test func amountUnitAndName() {
        #expect(GroceryText("4 tomatoes") == GroceryText(name: "tomatoes", amount: 4, unit: nil))
        #expect(GroceryText("2 kg potatoes") == GroceryText(name: "potatoes", amount: 2, unit: "kg"))
        #expect(GroceryText("500g flour") == GroceryText(name: "flour", amount: 500, unit: "g"))
        #expect(GroceryText("1/2 cup sugar") == GroceryText(name: "sugar", amount: 0.5, unit: "cup"))
        #expect(GroceryText("1,5 l milk") == GroceryText(name: "milk", amount: 1.5, unit: "l"))
    }

    @Test func plainNamesStayWhole() {
        #expect(GroceryText("oat milk") == GroceryText(name: "oat milk", amount: nil, unit: nil))
        #expect(GroceryText("7up") == GroceryText(name: "7up", amount: nil, unit: nil))
        #expect(GroceryText("12") == GroceryText(name: "12", amount: nil, unit: nil))
    }
}
