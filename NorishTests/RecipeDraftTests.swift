import Foundation
import Testing
@testable import Norish

@MainActor
struct RecipeDraftTests {
    private func recipe() throws -> Recipe {
        let json = """
        {"id":"r1","name":"Pasta","description":null,"url":null,"servings":2,"prepMinutes":5,"cookMinutes":10,
         "totalMinutes":null,"notes":null,"systemUsed":"metric","calories":null,"fat":null,"carbs":null,"protein":null,
         "version":3,"tags":[],"images":[],"author":null,
         "recipeIngredients":[
           {"id":"i1","ingredientName":"spaghetti","amount":200,"unit":"g","order":0,"ingredientId":"f1","systemUsed":"metric","version":1},
           {"id":"i2","ingredientName":"lemon","amount":1,"unit":null,"order":1,"ingredientId":null,"systemUsed":"metric","version":1},
           {"id":"i3","ingredientName":"garlic","amount":2,"unit":"cloves","order":2,"ingredientId":null,"systemUsed":"metric","version":1}],
         "steps":[
           {"step":"Boil.","order":0,"systemUsed":"metric","images":[],"version":2,
            "stepIngredients":[{"ingredientOrder":0,"share":1,"order":0}]},
           {"step":"Fry garlic with lemon.","order":1,"systemUsed":"metric","images":[],"version":2,
            "stepIngredients":[{"ingredientOrder":1,"share":1,"order":0},{"ingredientOrder":2,"share":0.5,"order":1}]}]}
        """
        return try JSONCoding.decoder.decode(Recipe.self, from: Data(json.utf8))
    }

    @Test func untouchedDraftIsUnchanged() throws {
        let recipe = try recipe()
        #expect(RecipeDraft(recipe) == RecipeDraft(recipe))
        #expect(RecipeDraft(recipe).ingredients.map(\.text) == ["200 g spaghetti", "1 lemon", "2 cloves garlic"])
    }

    @Test func keptLinesKeepTheirFoodAndChangedOnesAreRead() throws {
        var draft = RecipeDraft(try recipe())
        draft.ingredients[1].text = "2 lemons"
        draft.ingredients.append(.init(text: "# Topping"))
        let edit = draft.edit
        #expect(edit.recipeIngredients[0].ingredientId == "f1")
        #expect(edit.recipeIngredients[0].id == "i1")
        #expect(edit.recipeIngredients[1].ingredientName == "lemons")
        #expect(edit.recipeIngredients[1].amount == 2)
        #expect(edit.recipeIngredients[1].id == "i2")
        #expect(edit.recipeIngredients[3].ingredientName == "# Topping")
        #expect(edit.recipeIngredients[3].amount == nil)
    }

    @Test func stepReferencesFollowTheirLines() throws {
        var draft = RecipeDraft(try recipe())
        draft.ingredients.remove(at: 0) // spaghetti goes; lemon and garlic move up
        let steps = draft.edit.steps
        #expect(steps[0].stepIngredients.isEmpty)
        #expect(steps[1].stepIngredients.map(\.ingredientOrder) == [0, 1])
        #expect(steps[1].stepIngredients.map(\.share) == [1, 0.5])
    }
}
