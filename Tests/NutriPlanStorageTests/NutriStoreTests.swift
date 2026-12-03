import Foundation
import Testing
import NutriPlanCore
@testable import NutriPlanStorage

struct NutriStoreTests {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("nutriplan-tests-\(UUID().uuidString)", isDirectory: true)

    private func makeStore() throws -> NutriStore { try NutriStore(directory: directory) }

    @Test func savesAndLoadsEverything() throws {
        let store = try makeStore()
        let eggs = try store.save(Product(nameCZ: "Vejce M", brand: "Tesco", measureDomain: .count, packageSize: 10, avgUnitWeightG: 55, priceCZK: 69))
        let recipeID = try store.save(Recipe(title: "Омлет", instructions: "Збити", tags: "сніданок", ingredients: [
            RecipeIngredient(productID: eggs, nameRaw: "яйця", quantity: 3, unitNote: "шт"),
            RecipeIngredient(productID: nil, nameRaw: "шафран", quantity: 1, unitNote: "щіпка"),
        ]))
        var library = try store.load()
        #expect(library.products.count == 1)
        let recipe = try #require(library.recipe(recipeID))
        #expect(recipe.ingredients.map(\.nameRaw) == ["яйця", "шафран"])
        #expect(recipe.ingredients[0].productID == eggs)
        #expect(recipe.ingredients[1].productID == nil)
        #expect(recipe.tags == "сніданок")

        // Editing replaces the ingredients.
        var edited = recipe
        edited.ingredients.removeLast()
        try store.save(edited)
        library = try store.load()
        #expect(library.recipe(recipeID)?.ingredients.count == 1)
    }

    @Test func orderKeepsThePriceSnapshot() throws {
        let store = try makeStore()
        let id = try store.save(Product(nameCZ: "Máslo", packageSize: 250, priceCZK: 45))
        let recipeID = try store.save(Recipe(title: "Тост", ingredients: [RecipeIngredient(productID: id, nameRaw: "масло", quantity: 20)]))
        var library = try store.load()
        let dishes = [PlannedDish(recipeID: recipeID, times: 3)]
        let items = ShoppingCalculator.consolidate(dishes: dishes, recipes: library.recipesByID, products: library.productsByID)
        let orderID = try store.createOrder(dishes: dishes, items: items)

        var product = try #require(library.product(id))
        product.priceCZK = 60
        try store.save(product)
        library = try store.load()
        let order = try #require(library.orders.first { $0.id == orderID })
        #expect(order.items.first?.unitPriceSnapshot == 45)
        #expect(order.items.first?.lineTotalSnapshot == 45)
        #expect(order.dishes == dishes)

        let itemID = try #require(order.items.first?.id)
        try store.setChecked(itemID: itemID, true)
        #expect(try store.load().orders.first?.items.first?.checked == true)
        try store.setAllChecked(orderID: orderID, false)
        #expect(try store.load().orders.first?.checkedCount == 0)
    }

    @Test func aRecipeAppearsOnceInAnOrder() throws {
        let store = try makeStore()
        let recipeID = try store.save(Recipe(title: "Суп"))
        #expect(throws: (any Error).self) {
            try store.createOrder(dishes: [PlannedDish(recipeID: recipeID, times: 1), PlannedDish(recipeID: recipeID, times: 2)], items: [])
        }
        #expect(try store.load().orders.isEmpty)
    }

    @Test func usedItemsAreArchivedNotDeleted() throws {
        let store = try makeStore()
        let used = try store.save(Product(nameCZ: "Rýže", packageSize: 1000))
        let unused = try store.save(Product(nameCZ: "Cukr", packageSize: 1000))
        let recipeID = try store.save(Recipe(title: "Рис", ingredients: [RecipeIngredient(productID: used, nameRaw: "рис", quantity: 100)]))
        let lonely = try store.save(Recipe(title: "Чай"))
        try store.createOrder(dishes: [PlannedDish(recipeID: recipeID, times: 1)], items: [])

        #expect(try store.remove(productID: used) == .archived)
        #expect(try store.remove(productID: unused) == .deleted)
        #expect(try store.remove(recipeID: recipeID) == .archived)
        #expect(try store.remove(recipeID: lonely) == .deleted)
        let library = try store.load()
        #expect(library.products.map(\.archived) == [true])
        #expect(library.recipes.map(\.archived) == [true])
    }

    @Test func importUpdatesByNameAndBrand() throws {
        let store = try makeStore()
        try store.save(Product(nameCZ: "Vejce M", brand: "Tesco", measureDomain: .count, packageSize: 10, priceCZK: 60, aliases: "яйця"))
        let summary = try store.importProducts([
            Product(nameCZ: "vejce m", brand: "TESCO", measureDomain: .count, packageSize: 10, priceCZK: 69),
            Product(nameCZ: "Mrkev", packageSize: 1000),
        ])
        #expect(summary == NutriStore.ImportSummary(added: 1, updated: 1))
        let library = try store.load()
        #expect(library.products.count == 2)
        let eggs = try #require(library.products.first { $0.nameCZ.lowercased() == "vejce m" })
        #expect(eggs.priceCZK == 69)
        #expect(eggs.aliases == "яйця")
    }

    @Test func replaceAllRestoresABackupWithIDs() throws {
        let store = try makeStore()
        try store.addSampleData()
        let recipeID = try #require(try store.load().recipes.first?.id)
        try store.createOrder(dishes: [PlannedDish(recipeID: recipeID, times: 2)], items: [])
        try store.save(Analysis(orderIDs: [1], inputText: "in", resultText: "out", source: .manual))
        let original = try store.load()

        let other = try NutriStore(directory: directory.appendingPathComponent("other"))
        try other.replaceAll(with: try Backup.decode(Backup(library: original).encoded()).library)
        let restored = try other.load()
        #expect(restored.products.map(\.id) == original.products.map(\.id))
        // Ingredient rows get new ids; their content and order must survive.
        let content = { (library: Library) in library.recipes.map { $0.ingredients.map { "\($0.recipeID)|\($0.nameRaw)|\($0.productID ?? 0)|\($0.quantity)" } } }
        #expect(content(restored) == content(original))
        #expect(restored.orders.map(\.dishes) == original.orders.map(\.dishes))
        #expect(restored.analyses.map(\.resultText) == ["out"])

        // New rows continue after the restored ids.
        let newID = try other.save(Product(nameCZ: "Nový", packageSize: 1))
        #expect(newID > original.products.map(\.id).max() ?? 0)
    }

    @Test func sampleDataIsIdempotent() throws {
        let store = try makeStore()
        try store.addSampleData()
        try store.addSampleData()
        let library = try store.load()
        #expect(library.products.count == 20)
        #expect(library.recipes.count == 3)
    }

    @Test func appliesAnUpdateFileWithoutRemovingAnything() throws {
        let store = try makeStore()
        let recipeID = try store.save(Recipe(title: "Омлет", instructions: "Збити", ingredients: [
            RecipeIngredient(nameRaw: "яйця", quantity: 3, unitNote: "шт"),
            RecipeIngredient(nameRaw: "сіль", quantity: 0, unitNote: "щіпка"),
        ]))
        let update = LibraryUpdate(products: [
            .init(nameCZ: "Vejce M", brand: "Tesco", measureDomain: .count, packageSize: 10, avgUnitWeightG: 55, priceCZK: 69),
        ], recipes: [
            .init(title: "Омлет", ingredients: [.init(name: "Яйця", quantity: 3, product: .init(nameCZ: "Vejce M", brand: "Tesco"))]),
            .init(title: "Борщ", ingredients: [.init(name: "буряк", quantity: 300, unitNote: "г")]),
        ])
        let summary = try store.apply(update)
        #expect(summary.productsAdded == 1)
        #expect(summary.recipesAdded == 1)
        #expect(summary.recipesUpdated == 1)
        #expect(summary.ingredientsLinked == 1)

        let library = try store.load()
        let eggs = try #require(library.products.first)
        #expect(eggs.id > 0)
        #expect(eggs.priceCZK == 69)
        #expect(eggs.aliases == "Яйця")
        let omelette = try #require(library.recipe(recipeID))
        #expect(omelette.instructions == "Збити")
        #expect(omelette.ingredients.map(\.productID) == [eggs.id, nil])
        #expect(omelette.ingredients.first?.unitNote == "шт")
        #expect(library.recipes.contains { $0.title == "Борщ" && $0.ingredients.count == 1 })

        // The same file again changes nothing.
        #expect(!update.applied(to: library).summary.hasChanges)
    }

    @Test func schemaIsVersion3WithDiaryFields() throws {
        let store = try makeStore()
        #expect(try store.database.query("PRAGMA user_version").first?.first ?? nil == "3")
        let id = try store.save(Product(nameCZ: "Kofola", packageSize: 2000, caloriesPer100: 33, barcode: "8593868001214",
                                        fiberPer100: 0, sugarsPer100: 8.2, saturatedFatPer100: 0, saltPer100: 0.02))
        let recipeID = try store.save(Recipe(title: "Гуляш", ingredients: [], servings: 4))
        let library = try store.load()
        let product = try #require(library.product(id))
        #expect(product.barcode == "8593868001214")
        #expect(product.sugarsPer100 == 8.2)
        #expect(product.saltPer100 == 0.02)
        #expect(library.recipe(recipeID)?.servings == 4)
        // The same fields survive a full replace (restore from a backup).
        try store.replaceAll(with: library)
        #expect(try store.load().product(id)?.barcode == "8593868001214")
        #expect(try store.load().recipe(recipeID)?.servings == 4)
    }

    @Test func diaryRecordsByDayFavouritesAndRecent() throws {
        let store = try makeStore()
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today)!
        let apple = FoodBase.food("apple")!.item()
        let water = FoodBase.food("water")!.item(grams: 500)
        let breakfast = try store.save(DiaryEntry(eatenAt: today.addingTimeInterval(8 * 3600), meal: .breakfast, title: "Яблуко", note: "зелене", items: [apple]))
        _ = try store.save(DiaryEntry(eatenAt: today.addingTimeInterval(9 * 3600), meal: .drinks, title: "Вода", items: [water]))
        _ = try store.save(DiaryEntry(eatenAt: yesterday.addingTimeInterval(12 * 3600), meal: .lunch, title: "яблуко", items: [apple]))

        let todays = try store.diaryEntries(from: today, to: today)
        #expect(todays.map(\.title) == ["Яблуко", "Вода"])
        let first = try #require(todays.first)
        #expect(first.note == "зелене")
        #expect(first.items.first?.per100 == apple.per100)
        #expect(first.items.first?.foodKey == "apple")
        #expect(try store.diaryEntries(from: yesterday, to: today).count == 3)

        try store.setFavorite(diaryEntryID: breakfast, true)
        #expect(try store.favoriteDiaryEntries().map(\.id) == [breakfast])
        // Recent: one record per title (case ignored), newest first.
        let recent = try store.recentDiaryEntries()
        #expect(recent.map(\.title) == ["Вода", "Яблуко"])

        var edited = first
        edited.items[0].grams = 90
        edited.title = "Пів яблука"
        try store.save(edited)
        #expect(try store.diaryEntries(from: today, to: today).first?.items.first?.grams == 90)
        try store.deleteDiaryEntry(id: breakfast)
        #expect(try store.diaryEntries(from: today, to: today).count == 1)

        let all = try store.allDiaryEntries()
        try store.replaceDiary(with: [])
        #expect(try store.allDiaryEntries().isEmpty)
        try store.replaceDiary(with: all)
        #expect(try store.allDiaryEntries().map(\.id) == all.map(\.id))
    }

    @Test func userFoodsAreSavedOncePerNameAndRestored() throws {
        let store = try makeStore()
        var per100 = Nutrients()
        per100[.kcal] = 250
        let id = try store.save(UserFood(name: "Песто", per100: per100, portionGrams: 15, origin: .ai))
        per100[.kcal] = 430
        // Learning the same name again updates the food instead of adding a second one.
        #expect(try store.save(UserFood(name: "песто", per100: per100, portionGrams: 20, origin: .label)) == id)
        var foods = try store.userFoods()
        #expect(foods.count == 1 && foods[0].per100[.kcal] == 430 && foods[0].origin == .label && foods[0].portionGrams == 20)

        let backup = try Backup.decode(Backup(library: Library(), userFoods: foods).encoded())
        try store.deleteUserFood(id: id)
        #expect(try store.userFoods().isEmpty)
        try store.replaceUserFoods(with: try #require(backup.userFoods))
        foods = try store.userFoods()
        #expect(foods.map(\.id) == [id] && foods[0].name == "песто")
    }

    @Test func aiAnswersAreCachedAndCounted() throws {
        let store = try makeStore()
        let start = Date().addingTimeInterval(-60)
        #expect(try store.cachedAnswer(key: "k1") == nil)
        try store.storeAnswer(key: "k1", kind: "photo", model: "claude-haiku-5-5", answer: "{}", usage: TokenUsage(input: 1000, output: 200), cost: 0.0002)
        try store.storeAnswer(key: "k2", kind: "text", model: "claude-opus-5-5", answer: "{}", usage: TokenUsage(), cost: 0.01)
        try store.storeAnswer(key: "off:123", kind: "off", model: "openfoodfacts", answer: "{}", usage: TokenUsage(), cost: 0)
        #expect(try store.cachedAnswer(key: "k1")?.model == "claude-haiku-5-5")
        let usage = try store.aiUsage(since: start)
        #expect(usage.requests == 2)                 // barcode lookups are not AI requests
        #expect(abs(usage.costUSD - 0.0102) < 1e-9)
        #expect(try store.aiUsage(since: Date().addingTimeInterval(60)).requests == 0)
    }

    @Test func dailyBackupsArePruned() throws {
        let manager = BackupManager(storageDirectory: directory)
        let library = Library(products: [Product(id: 1, nameCZ: "A", packageSize: 1)])
        for day in 0..<16 {
            try manager.writeDaily(library, date: Date(timeIntervalSince1970: Double(day) * 86_400))
        }
        #expect(manager.list().count == BackupManager.keep)
        #expect(try manager.writeDaily(library, date: Date(timeIntervalSince1970: 15 * 86_400)) == nil)
    }
}
