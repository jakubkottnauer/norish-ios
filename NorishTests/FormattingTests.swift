import Foundation
import Testing
@testable import Norish

@MainActor
struct FormattingTests {
    @Test func headingLinesFollowTheServerRule() {
        #expect(HeadingLine.text("# For the sauce") == "For the sauce")
        #expect(HeadingLine.text("  ##Compote  ") == "Compote")
        #expect(HeadingLine.text("2 eggs") == nil)
        #expect(HeadingLine.text("salt #1") == nil)
    }

    @Test func rowsGroupUnderTheirHeadings() {
        let rows = ["1 onion", "# Sauce", "2 tomatoes", "1 tsp salt", "# Topping", "basil"]
        let sections = RecipeSection.group(rows, heading: HeadingLine.text)
        #expect(sections.map(\.title) == [nil, "Sauce", "Topping"])
        #expect(sections.map(\.rows) == [["1 onion"], ["2 tomatoes", "1 tsp salt"], ["basil"]])
    }

    @Test func aHeadingWithNothingUnderItStillShows() {
        let sections = RecipeSection.group(["# Later"], heading: HeadingLine.text)
        #expect(sections.count == 1)
        #expect(sections[0].rows.isEmpty)
    }

    @Test func amountsReadAsKitchenFractions() {
        #expect(IngredientFormat.number(0.5) == "½")
        #expect(IngredientFormat.number(1.25) == "1¼")
        #expect(IngredientFormat.number(2) == "2")
        #expect(IngredientFormat.number(250) == "250")
        #expect(IngredientFormat.number(1.0 / 3) == "⅓")
    }

    @Test func quantitiesScaleAndUseTheUnitTable() {
        #expect(IngredientFormat.quantity(amount: 250, unit: "gram", scale: 2) == "500 g")
        #expect(IngredientFormat.quantity(amount: 1, unit: "tablespoon", scale: 0.5) == "½ tbsp")
        #expect(IngredientFormat.quantity(amount: 3, unit: "", scale: 1) == "3")
        #expect(IngredientFormat.quantity(amount: nil, unit: "gram", scale: 1) == nil)
    }

    @Test func durationsAreFoundInStepText() {
        #expect(StepDuration.find(in: "Simmer for 10 minutes, then rest 5 mins.") == [10, 5])
        #expect(StepDuration.find(in: "Grill for 8–10 minutes until caramelised.") == [10])
        #expect(StepDuration.find(in: "Roast for 1 hour.") == [60])
        #expect(StepDuration.find(in: "Add 2 eggs.") == [])
        #expect(StepDuration.find(in: "Bake for 1.5 hours.") == [90])
        #expect(StepDuration.find(in: "Braise for 1 1/2 hours.") == [90])
        #expect(StepDuration.find(in: "Add 2 minced garlic cloves and 6 mini peppers.") == [])
        #expect(StepDuration.find(in: "Rest for 30 min.") == [30])
    }

    @Test func cookStepsFoldHeadingsIntoSections() {
        let steps = [
            Step(step: "# Compote", order: 0, systemUsed: .metric, images: nil),
            Step(step: "Simmer.", order: 1, systemUsed: .metric, images: nil),
            Step(step: "# Pancakes", order: 2, systemUsed: .metric, images: nil),
            Step(step: "Whisk.", order: 3, systemUsed: .metric, images: nil),
        ]
        let cook = CookStep.build(steps)
        #expect(cook.map(\.number) == [1, 2])
        #expect(cook.map(\.section) == ["Compote", "Pancakes"])
    }

    @Test func serverAddressesNormalize() {
        #expect(ServerAddress.normalize("norish.home.lan")?.absoluteString == "https://norish.home.lan")
        #expect(ServerAddress.normalize("http://192.168.1.4:3000/")?.absoluteString == "http://192.168.1.4:3000")
        #expect(ServerAddress.normalize("https://ex.com/norish/")?.absoluteString == "https://ex.com/norish")
        #expect(ServerAddress.normalize("ftp://ex.com") == nil)
        #expect(ServerAddress.normalize("not a url") == nil)
    }

    @Test func serverPathsResolveUnderTheBasePath() {
        let server = URL(string: "https://ex.com/norish")!
        #expect(ServerAddress.resolve("/recipes/1/a.webp", against: server)?.absoluteString == "https://ex.com/norish/recipes/1/a.webp")
        #expect(ServerAddress.resolve("https://cdn.ex.com/a.png", against: server)?.absoluteString == "https://cdn.ex.com/a.png")
        #expect(ServerAddress.resolve(nil, against: server) == nil)
    }

    @Test func recipesDecodeFromTheServerShape() throws {
        let json = """
        {"result":{"data":{"json":{"id":"r1","name":"Pad Thai","description":null,"url":null,"servings":2,
        "prepMinutes":15,"cookMinutes":10,"totalMinutes":null,"notes":null,"systemUsed":"metric","calories":540,
        "fat":"18.00","carbs":null,"protein":null,"version":3,"tags":[{"name":"noodles","version":1}],
        "author":{"id":"u1","name":"Ada","image":null,"version":1},
        "recipeIngredients":[
          {"id":"a","ingredientName":"fish sauce","amount":2,"unit":"tablespoon","order":1,"ingredientId":"i","systemUsed":"metric","version":1},
          {"id":"b","ingredientName":"# Sauce","amount":null,"unit":"","order":0,"ingredientId":null,"systemUsed":"metric","version":1},
          {"id":"c","ingredientName":"fish sauce","amount":1,"unit":"fluid_ounce","order":1,"ingredientId":"i","systemUsed":"us","version":1}],
        "steps":[{"step":"Soak noodles.","systemUsed":"metric","order":0,"version":1,"images":[],"stepIngredients":[]}],
        "images":[{"id":"x","image":"/recipes/r1/a.webp","order":0,"generated":false,"version":1}],
        "createdAt":"2026-11-01T10:00:00.000Z"}},"meta":{"values":{"createdAt":["Date"]}}}}
        """
        struct Box: Decodable { struct R: Decodable { struct D: Decodable { let json: Recipe }; let data: D }; let result: R }
        let recipe = try JSONCoding.decoder.decode(Box.self, from: Data(json.utf8)).result.data.json
        #expect(recipe.minutes == 25)
        #expect(recipe.orderedIngredients.map(\.id) == ["b", "a"]) // US lines left out, headings kept in order
        #expect(recipe.heroImage == "/recipes/r1/a.webp")
    }
}
