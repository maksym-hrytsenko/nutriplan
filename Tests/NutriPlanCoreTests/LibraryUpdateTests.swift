import Foundation
import Testing
@testable import NutriPlanCore

struct LibraryUpdateTests {
    /// Eggs with nutrition and the alias "яйця"; an omelette whose ingredients have no products.
    private func library() -> Library {
        let eggs = Product(id: 1, nameCZ: "Vejce M", brand: "Tesco", measureDomain: .count, packageSize: 10, avgUnitWeightG: 55,
                           priceCZK: 69, caloriesPer100: 143, proteinPer100: 13, fatPer100: 10, carbsPer100: 1, aliases: "яйця")
        let omelette = Recipe(id: 10, title: "Омлет", instructions: "Збити", ingredients: [
            RecipeIngredient(id: 100, recipeID: 10, nameRaw: "Молоко", quantity: 100, unitNote: "мл", position: 0),
            RecipeIngredient(id: 101, recipeID: 10, nameRaw: "сіль", quantity: 0, unitNote: "щіпка", position: 1),
        ])
        return Library(products: [eggs], recipes: [omelette])
    }

    @Test func decodesAndChecksFormatAndVersion() throws {
        let json = """
        {"format": "nutriplan-update", "version": 1, "note": "Tesco 5.12.",
         "products": [{"name_cz": "Mléko polotučné", "brand": "Tesco", "package_size": 1000, "price_czk": 24.9}],
         "recipes": [{"title": "Омлет", "ingredients": [
            {"name": "молоко", "quantity": 100, "product": {"name_cz": "Mléko polotučné", "brand": "Tesco"}}]}]}
        """
        let data = Data(json.utf8)
        #expect(LibraryUpdate.isUpdate(data))
        let update = try LibraryUpdate.decode(data)
        #expect(update.note == "Tesco 5.12.")
        #expect(update.products.first?.priceCZK == 24.9)
        #expect(update.products.first?.measureDomain == nil)
        #expect(update.recipes.first?.ingredients.first?.product?.nameCZ == "Mléko polotučné")

        let backup = Data(#"{"format": "nutriplan-backup", "version": 1}"#.utf8)
        #expect(!LibraryUpdate.isUpdate(backup))
        #expect(throws: LibraryUpdate.UpdateError.notAnUpdate) { try LibraryUpdate.decode(backup) }
        let newer = Data(#"{"format": "nutriplan-update", "version": 2}"#.utf8)
        #expect(throws: LibraryUpdate.UpdateError.newerVersion(2)) { try LibraryUpdate.decode(newer) }
        #expect(try LibraryUpdate.decode(Data(#"{"format": "nutriplan-update"}"#.utf8)).recipes.isEmpty)
    }

    @Test func linksIngredientsToProductsAndLearnsAliases() throws {
        let update = LibraryUpdate(products: [
            .init(nameCZ: "Mléko polotučné", brand: "Tesco", packageSize: 1000, priceCZK: 24.9),
        ], recipes: [
            .init(title: "омлет", instructions: "Інший текст", ingredients: [
                .init(name: "молоко", quantity: 100, product: .init(nameCZ: "mleko polotucne", brand: "TESCO")),
                .init(name: "яйця", quantity: 3, unitNote: "шт", product: .init(nameCZ: "Vejce M")),
                .init(name: "цибуля", quantity: 50, unitNote: "г", product: .init(nameCZ: "Cibule")),
            ]),
        ])
        let result = update.applied(to: library())
        #expect(result.summary.productsAdded == 1)
        #expect(result.summary.productsUpdated == 0)
        #expect(result.summary.recipesAdded == 0)
        #expect(result.summary.recipesUpdated == 1)
        #expect(result.summary.ingredientsLinked == 2)
        #expect(result.summary.unresolved == 1)

        let milk = try #require(result.products.first { $0.nameCZ == "Mléko polotučné" })
        #expect(milk.id < 0)
        #expect(milk.aliases == "молоко")
        let recipe = try #require(result.recipes.first)
        #expect(recipe.id == 10)
        #expect(recipe.instructions == "Збити")
        // Nothing is removed; new ingredients are appended.
        #expect(recipe.ingredients.map(\.nameRaw) == ["Молоко", "сіль", "яйця", "цибуля"])
        #expect(recipe.ingredients[0].productID == milk.id)
        // A reference without a brand resolves the only product with that name.
        #expect(recipe.ingredients[2].productID == 1)
        #expect(recipe.ingredients[3].productID == nil)
        // "яйця" is already an alias of the eggs, so the product is not touched.
        #expect(!result.products.contains { $0.id == 1 })
    }

    @Test func changesOnlyTheGivenFieldsOfAProduct() throws {
        let update = LibraryUpdate(products: [.init(nameCZ: "vejce m", brand: "Tesco", priceCZK: 74.9, aliases: "eggs, Яйця")])
        let result = update.applied(to: library())
        #expect(result.summary.productsUpdated == 1)
        let eggs = try #require(result.products.first)
        #expect(eggs.id == 1)
        #expect(eggs.priceCZK == 74.9)
        #expect(eggs.caloriesPer100 == 143)
        #expect(eggs.packageSize == 10)
        #expect(eggs.measureDomain == .count)
        #expect(eggs.aliases == "яйця, eggs")
    }

    @Test func addsNewRecipesAndSkipsProductsWithoutAPackage() throws {
        let update = LibraryUpdate(products: [.init(nameCZ: "Šafrán")], recipes: [
            .init(title: "Борщ", instructions: "Зварити", tags: "обід", ingredients: [
                .init(name: "буряк", quantity: 300, unitNote: "г"),
                .init(name: "сіль"),
            ]),
        ])
        let result = update.applied(to: library())
        #expect(result.summary.productsSkipped == 1)
        #expect(result.summary.recipesAdded == 1)
        #expect(result.products.isEmpty)
        let borscht = try #require(result.recipes.first)
        #expect(borscht.id == 0)
        #expect(borscht.instructions == "Зварити")
        #expect(borscht.tags == "обід")
        #expect(borscht.ingredients.map(\.nameRaw) == ["буряк", "сіль"])
        #expect(borscht.ingredients.allSatisfy { $0.productID == nil })
        #expect(!LibraryUpdate().applied(to: library()).summary.hasChanges)
    }

    @Test func unlinkedNeedsAreSummedByNameAndUnit() {
        let products: [Int64: Product] = [1: Product(id: 1, nameCZ: "Vejce M", measureDomain: .count, packageSize: 10)]
        let a = Recipe(id: 1, title: "A", ingredients: [
            RecipeIngredient(nameRaw: "Курячі стегна", quantity: 300, unitNote: "г"),
            RecipeIngredient(productID: 1, nameRaw: "яйця", quantity: 2),
            RecipeIngredient(productID: 99, nameRaw: "сир", quantity: 100, unitNote: "г"), // its product is gone
        ])
        let b = Recipe(id: 2, title: "B", ingredients: [
            RecipeIngredient(nameRaw: "курячі  стегна", quantity: 200, unitNote: "г"),
            RecipeIngredient(nameRaw: "курячі стегна", quantity: 1, unitNote: "шт"),
            RecipeIngredient(nameRaw: "сіль", quantity: 0, unitNote: "щіпка"),
        ])
        let needs = ShoppingCalculator.unlinked(dishes: [PlannedDish(recipeID: 1, times: 2), PlannedDish(recipeID: 2, times: 1)],
                                                recipes: [1: a, 2: b], products: products)
        #expect(needs.map(\.name) == ["Курячі стегна", "сир", "курячі стегна", "сіль"])
        #expect(needs[0].quantity == 800)
        #expect(needs[0].recipeIDs == [1, 2])
        #expect(needs[0].amountText == "800 г")
        #expect(needs[1].quantity == 200)
        #expect(needs[2].quantity == 1)
        #expect(needs[2].unitNote == "шт")
        #expect(needs[3].amountText == "щіпка")
        // The shopping list itself still has only the linked eggs.
        let items = ShoppingCalculator.consolidate(dishes: [PlannedDish(recipeID: 1, times: 2)], recipes: [1: a, 2: b], products: products)
        #expect(items.map(\.productID) == [1])
    }

    @Test func namesAreComparedWithoutCaseDiacriticsAndSpaces() {
        #expect(NameKey.make("  Mléko   polotučné ") == NameKey.make("mleko polotucne"))
        #expect(NameKey.union("яйця, Eggs", "eggs, вейця", nil) == "яйця, Eggs, вейця")
        #expect(NameKey.union(nil, " ") == nil)
    }
}
