import Foundation
import Testing
@testable import NutriPlanCore

/// Catalog and recipes like the bot's seed (BOT_SPEC examples).
enum Fixture {
    static let eggs = Product(id: 1, nameCZ: "Vejce M", brand: "Tesco", measureDomain: .count, packageSize: 10, avgUnitWeightG: 55,
                              priceCZK: 69, caloriesPer100: 143, proteinPer100: 13, fatPer100: 10, carbsPer100: 1, category: "vejce")
    static let chicken = Product(id: 2, nameCZ: "Kuřecí prsní řízky", brand: "Vodňany", packageSize: 500, priceCZK: 109,
                                 caloriesPer100: 110, proteinPer100: 23, fatPer100: 2, carbsPer100: 0, category: "maso")
    static let rice = Product(id: 3, nameCZ: "Rýže dlouhozrnná", packageSize: 1000, priceCZK: nil,
                              caloriesPer100: 349, proteinPer100: 7.1, fatPer100: 0.7, carbsPer100: 78)
    static let garlic = Product(id: 4, nameCZ: "Česnek", measureDomain: .count, packageSize: 3, avgUnitWeightG: nil, priceCZK: 15,
                                caloriesPer100: 149, proteinPer100: 6.4, fatPer100: 0.5, carbsPer100: 33)
    static let products = Dictionary(uniqueKeysWithValues: [eggs, chicken, rice, garlic].map { ($0.id, $0) })

    static let omelette = Recipe(id: 10, title: "Омлет", ingredients: [
        RecipeIngredient(productID: 1, nameRaw: "яйця", quantity: 3),
        RecipeIngredient(productID: nil, nameRaw: "шафран", quantity: 1, unitNote: "щіпка"),
    ])
    static let chickenRice = Recipe(id: 11, title: "Курка з рисом", ingredients: [
        RecipeIngredient(productID: 2, nameRaw: "філе", quantity: 300),
        RecipeIngredient(productID: 3, nameRaw: "рис", quantity: 150),
        RecipeIngredient(productID: 4, nameRaw: "часник", quantity: 1),
    ])
    static let recipes = Dictionary(uniqueKeysWithValues: [omelette, chickenRice].map { ($0.id, $0) })
}

struct ShoppingCalculatorTests {
    @Test func consolidatesAndRoundsUpToPackages() {
        let items = ShoppingCalculator.consolidate(
            dishes: [PlannedDish(recipeID: 10, times: 4), PlannedDish(recipeID: 11, times: 2)],
            recipes: Fixture.recipes, products: Fixture.products)
        let byProduct = Dictionary(uniqueKeysWithValues: items.map { ($0.productID, $0) })
        // 3 eggs × 4 = 12 pieces → 2 packs of 10.
        #expect(byProduct[1]?.quantityNeeded == 12)
        #expect(byProduct[1]?.packageCount == 2)
        #expect(byProduct[1]?.quantityToBuy == 20)
        #expect(byProduct[1]?.lineTotalSnapshot == 138)
        // 300 g × 2 = 600 g → 2 packs of 500 g.
        #expect(byProduct[2]?.packageCount == 2)
        #expect(byProduct[2]?.lineTotalSnapshot == 218)
        // Unknown price: line without a total.
        #expect(byProduct[3]?.packageCount == 1)
        #expect(byProduct[3]?.lineTotalSnapshot == nil)
        // The unlinked ingredient never reaches the list.
        #expect(items.count == 4)
    }

    @Test func totalsCountKnownPricesAndPerDay() {
        let items = ShoppingCalculator.consolidate(dishes: [PlannedDish(recipeID: 11, times: 1)], recipes: Fixture.recipes, products: Fixture.products)
        let totals = ShoppingTotals(lines: items.map(\.lineTotalSnapshot))
        #expect(totals.total == 109 + 15)
        #expect(totals.knownPriceCount == 2)
        #expect(totals.lineCount == 3)
        #expect(totals.isPartial)
        #expect(abs(totals.perDay - 124.0 / 7) < 0.0001)
        #expect(ShoppingTotals(lines: []).perDay == 0)
    }

    @Test func floatingPointSumsDoNotAddAPackage() {
        let product = Product(id: 1, nameCZ: "Mléko", packageSize: 0.3, priceCZK: 10)
        let recipe = Recipe(id: 1, title: "x", ingredients: [RecipeIngredient(productID: 1, nameRaw: "a", quantity: 0.1),
                                                              RecipeIngredient(productID: 1, nameRaw: "b", quantity: 0.2)])
        let items = ShoppingCalculator.consolidate(dishes: [PlannedDish(recipeID: 1, times: 1)], recipes: [1: recipe], products: [1: product])
        #expect(items.first?.packageCount == 1)
    }

    @Test func zeroQuantityStillBuysOnePackage() {
        let recipe = Recipe(id: 1, title: "x", ingredients: [RecipeIngredient(productID: 2, nameRaw: "a", quantity: 0)])
        let items = ShoppingCalculator.consolidate(dishes: [PlannedDish(recipeID: 1, times: 1)], recipes: [1: recipe], products: Fixture.products)
        #expect(items.first?.packageCount == 1)
    }

    @Test func choosingTheSameDishReplacesItsTimes() {
        var dishes = ShoppingCalculator.setTimes(3, for: 10, in: [])!
        dishes = ShoppingCalculator.setTimes(5, for: 10, in: dishes)!
        #expect(dishes == [PlannedDish(recipeID: 10, times: 5)])
        #expect(ShoppingCalculator.setTimes(0, for: 10, in: dishes) == nil)
        #expect(ShoppingCalculator.setTimes(100, for: 10, in: dishes) == nil)
    }

    @Test func otherNumberValidation() {
        #expect(ShoppingCalculator.parseTimes(" 7 ") == 7)
        #expect(ShoppingCalculator.parseTimes("0") == nil)
        #expect(ShoppingCalculator.parseTimes("-2") == nil)
        #expect(ShoppingCalculator.parseTimes("два") == nil)
        #expect(ShoppingCalculator.parseTimes("2.5") == nil)
    }
}

struct NutritionTests {
    @Test func aggregatesCurrentDataAndSkipsUnconvertible() {
        let order = Order(id: 1, createdAt: Date(timeIntervalSince1970: 0),
                          dishes: [PlannedDish(recipeID: 10, times: 2), PlannedDish(recipeID: 11, times: 1)], items: [])
        let s = NutritionCalculator.aggregate(orders: [order], recipes: Fixture.recipes, products: Fixture.products)
        // Eggs: 3 × 55 g × 2 = 330 g → 143 × 3.3 kcal. Chicken 300 g, rice 150 g. Garlic has no unit weight.
        let expected = 143 * 3.3 + 110 * 3 + 349 * 1.5
        #expect(abs(s.calories - expected) < 0.001)
        #expect(abs(s.protein - (13 * 3.3 + 23 * 3 + 7.1 * 1.5)) < 0.001)
        #expect(s.missingCount == 1)
        #expect(s.consideredCount == 4)
        #expect(s.orderCount == 1)
        #expect(s.dishCount == 2)
        #expect(s.cookingCount == 3)
        #expect(s.days == 7)
        #expect(s.isIncomplete)
    }

    @Test func ratingInputMentionsIncompleteData() {
        var s = NutritionSummary()
        s.orderCount = 2
        s.dishCount = 4
        s.calories = 14000
        s.missingCount = 3
        s.dates = [Date(timeIntervalSince1970: 1_726_617_600)]
        let text = DietRating.input(s)
        #expect(text.contains("днів: 14"))
        #expect(text.contains("14000 ккал"))
        #expect(text.contains("1000 ккал"))
        #expect(text.contains("неповні для 3"))
        #expect(text.contains("18.09"))
    }
}
