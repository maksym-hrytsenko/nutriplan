import Foundation
import Testing
@testable import NutriPlanCore

struct ExchangeTests {
    @Test func parsesTheBotCatalogFormat() throws {
        let csv = """
        name_cz,brand,measure_domain,package_size,avg_unit_weight_g,price_czk,calories_per_100,protein_per_100,fat_per_100,carbs_per_100,category
        Vejce M,Tesco,count,10,55,69,143,13,10,1,vejce
        Máslo,Tesco,weight,250,,45,741,0.7,82,0.6,mlecne
        ,Tesco,weight,250,,,,,,,
        Bad,,liters,1,,,,,,,
        Zero,,weight,0,,,,,,,
        """
        let result = ProductCSV.parse(csv)
        #expect(result.products.count == 2)
        #expect(result.errors.map(\.line) == [4, 5, 6])
        let eggs = try #require(result.products.first)
        #expect(eggs.measureDomain == .count)
        #expect(eggs.avgUnitWeightG == 55)
        #expect(eggs.priceCZK == 69)
        #expect(result.products[1].avgUnitWeightG == nil)
    }

    @Test func exportRoundTripsWithQuotes() {
        let product = Product(id: 1, nameCZ: "Eidam 30%, plátky", brand: "Tesco \"Value\"", packageSize: 100, priceCZK: 29.9,
                              aliases: "сир, cheese", tescoURL: "https://example.com/p?id=1")
        let parsed = ProductCSV.parse(ProductCSV.export([product])).products
        #expect(parsed.count == 1)
        #expect(parsed[0].nameCZ == product.nameCZ)
        #expect(parsed[0].brand == product.brand)
        #expect(parsed[0].priceCZK == 29.9)
        #expect(parsed[0].aliases == "сир, cheese")
        #expect(parsed[0].tescoURL == product.tescoURL)
    }

    @Test func sampleDataMatchesTheBotSeed() {
        #expect(SampleData.products.count == 20)
        let ids = Dictionary(uniqueKeysWithValues: SampleData.products.enumerated().map { ($0.element.nameCZ, Int64($0.offset + 1)) })
        let recipes = SampleData.recipes(productIDs: ids)
        #expect(recipes.count == 3)
        #expect(recipes[0].ingredients.allSatisfy { $0.productID != nil })
        #expect(recipes[2].unmatchedCount == 1)
    }

    @Test func backupRoundTripAndVersionCheck() throws {
        let library = Library(products: [Fixture.eggs], recipes: [Fixture.omelette],
                              orders: [Order(id: 5, dishes: [PlannedDish(recipeID: 10, times: 2)],
                                             items: [ShoppingItem(id: 1, productID: 1, quantityNeeded: 6, packageCount: 1, quantityToBuy: 10,
                                                                  unitPriceSnapshot: 69, lineTotalSnapshot: 69, checked: true)])],
                              analyses: [Analysis(id: 1, orderIDs: [5], inputText: "in", resultText: "out", source: .manual)])
        let data = try Backup(library: library).encoded()
        let decoded = try Backup.decode(data)
        #expect(decoded.library.products.first?.nameCZ == "Vejce M")
        #expect(decoded.library.orders.first?.items.first?.checked == true)
        #expect(decoded.library.recipes.first?.ingredients.count == 2)
        #expect(decoded.library.analyses.first?.orderIDs == [5])

        var json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        json["version"] = Backup.currentVersion + 1
        #expect(throws: Backup.BackupError.newerVersion(Backup.currentVersion + 1)) {
            try Backup.decode(JSONSerialization.data(withJSONObject: json))
        }
        #expect(throws: Backup.BackupError.notABackup) { try Backup.decode(Data("{}".utf8)) }
    }

    @Test func tescoLinks() {
        #expect(TescoLinks.url(for: Fixture.chicken)?.absoluteString
                == "https://nakup.itesco.cz/groceries/cs-CZ/search?query=Ku%C5%99ec%C3%AD%20prsn%C3%AD%20%C5%99%C3%ADzky")
        var direct = Fixture.eggs
        direct.tescoURL = "https://nakup.itesco.cz/groceries/cs-CZ/products/2001"
        #expect(TescoLinks.url(for: direct)?.absoluteString == direct.tescoURL)
        #expect(TescoLinks.url(for: Fixture.eggs, template: "https://shop.example/?q={query}")?.absoluteString == "https://shop.example/?q=Vejce%20M")
    }
}

struct ClaudeAPITests {
    @Test func requestHasVersionKeyAndNoSamplingParameters() throws {
        let body = ClaudeAPI.ratingBody(model: ClaudeModel.default.rawValue, summary: "дані")
        let request = try ClaudeAPI.request(apiKey: "test-key", body: body)
        #expect(request.url == ClaudeAPI.endpoint)
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "x-api-key") == "test-key")
        #expect(request.value(forHTTPHeaderField: "anthropic-version") == "2026-10-21")
        #expect(request.value(forHTTPHeaderField: "anthropic-beta") == ClaudeAPI.fallbackBeta)
        let json = try #require(try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any])
        #expect(json["model"] as? String == "claude-opus-5-5")
        #expect(json["fallbacks"] as? String == "default")
        #expect(json["temperature"] == nil && json["top_p"] == nil && json["top_k"] == nil)
        #expect((json["system"] as? String)?.hasPrefix("Оцінюй продукти/страви за такою системою") == true)
    }

    @Test func recognitionSendsImageAndCatalog() throws {
        let body = ClaudeAPI.recognitionBody(model: "claude-opus-5-5", imageJPEG: Data([1, 2, 3]), catalog: [Fixture.eggs, Fixture.chicken])
        let content = try #require(((body["messages"] as? [[String: Any]])?.first?["content"]) as? [[String: Any]])
        #expect(content.count == 3)
        #expect((content[0]["text"] as? String)?.contains("id=1; name_cz=Vejce M; brand=Tesco; domain=count; package_size=10") == true)
        let source = try #require(content[1]["source"] as? [String: Any])
        #expect(source["media_type"] as? String == "image/jpeg")
        #expect(source["data"] as? String == "AQID")
    }

    @Test func parsesTextAndErrors() throws {
        let ok = #"{"content":[{"type":"thinking","thinking":""},{"type":"text","text":"Q: 70/100"}],"stop_reason":"end_turn"}"#
        #expect(try ClaudeAPI.parseResponse(status: 200, data: Data(ok.utf8)) == "Q: 70/100")
        #expect(throws: ClaudeAPI.APIError.refusal) {
            try ClaudeAPI.parseResponse(status: 200, data: Data(#"{"content":[],"stop_reason":"refusal"}"#.utf8))
        }
        #expect(throws: ClaudeAPI.APIError.truncated) {
            try ClaudeAPI.parseResponse(status: 200, data: Data(#"{"content":[{"type":"text","text":"Q:"}],"stop_reason":"max_tokens"}"#.utf8))
        }
        #expect(throws: ClaudeAPI.APIError.http(status: 401, message: "invalid x-api-key")) {
            try ClaudeAPI.parseResponse(status: 401, data: Data(#"{"type":"error","error":{"type":"authentication_error","message":"invalid x-api-key"}}"#.utf8))
        }
    }

    @Test func parsesRecognizedRecipe() throws {
        let text = """
        ```json
        {"title": "Омлет", "instructions": "Збити й підсмажити", "ingredients": [
          {"name_raw": "яйця", "quantity": 3, "unit_note": "шт", "product_id": 1},
          {"name_raw": "шафран", "quantity": "1", "unit_note": "щіпка", "product_id": null},
          {"name_raw": "вигадка", "quantity": 5, "unit_note": "", "product_id": 999}
        ]}
        ```
        """
        let recipe = try RecognizedRecipe.parse(text, catalogIDs: [1, 2])
        #expect(recipe.title == "Омлет")
        #expect(recipe.ingredients.map(\.productID) == [1, nil, nil])
        #expect(recipe.ingredients[1].quantity == 1)
        #expect(recipe.ingredients[2].unitNote == nil)
        #expect(recipe.outcome == .success)
    }

    @Test func recognitionOutcomes() throws {
        let empty = try RecognizedRecipe.parse(#"{"title": null, "instructions": null, "ingredients": []}"#, catalogIDs: [])
        #expect(empty.outcome == .failure)
        let noSteps = try RecognizedRecipe.parse(#"{"title": "Суп", "instructions": "", "ingredients": [{"name_raw": "вода", "quantity": 1}]}"#, catalogIDs: [])
        #expect(noSteps.outcome == .partial(missingIngredients: false, missingSteps: true))
        #expect(throws: ClaudeAPI.APIError.badJSON) { try RecognizedRecipe.parse("Вибачте, не бачу рецепта", catalogIDs: []) }
    }

    @Test func ratingTemplateCheckAndPrompt() {
        #expect(DietRating.looksValid("Раціон…\nQ: 72/100 (якість — добре)\nS: 7/10 (…)\nR: 3/10 (…)\nВердикт:\n🟢 Хороший продукт"))
        #expect(!DietRating.looksValid("Q: 72/100"))
        // The rating system is kept verbatim (BOT_SPEC §6).
        #expect(Prompts.dietRating.contains("F — частота: F5 щодня, F4 кілька разів на тиждень, F3 1-2 рази на тиждень, F2 кілька разів на місяць, F1 краще уникати."))
        #expect(Prompts.recipeRecognition.contains("product_id"))
        #expect(DietRating.manualPrompt(NutritionSummary()).contains("---"))
    }

    @Test func analysisVerdict() {
        let analysis = Analysis(orderIDs: [1], inputText: "", resultText: "Раціон за 1 замовлення\nQ: 70/100\nВердикт:\n🟡 Нормальний продукт", source: .claude)
        #expect(analysis.verdict == "🟡 Нормальний продукт")
        #expect(analysis.headline == "Раціон за 1 замовлення")
    }
}

struct OnDeviceParsingTests {
    static let catalog = [
        Product(id: 1, nameCZ: "Vejce M", measureDomain: .count, packageSize: 10, avgUnitWeightG: 55, aliases: "яйця, яйце, eggs"),
        Product(id: 2, nameCZ: "Kuřecí prsní řízky", packageSize: 500, aliases: "куряче філе, курка"),
        Product(id: 3, nameCZ: "Mléko polotučné", packageSize: 1000, aliases: "молоко"),
        Product(id: 4, nameCZ: "Máslo", packageSize: 250, aliases: "масло вершкове"),
    ]

    @Test func parsesIngredientLines() throws {
        let a = try #require(RecipeTextParser.parseIngredient("• Куряче філе — 300 г"))
        #expect(a.name == "Куряче філе")
        #expect(a.baseQuantity == 300)
        #expect(a.domain == .weight)
        let b = try #require(RecipeTextParser.parseIngredient("Молоко 1,5 л"))
        #expect(b.baseQuantity == 1500)
        let c = try #require(RecipeTextParser.parseIngredient("3 яйця"))
        #expect(c.name == "яйця")
        #expect(c.domain == .count)
        #expect(RecipeTextParser.parseIngredient("Розігріти сковороду на середньому вогні протягом 5 хвилин, потім додати масло") == nil)
    }

    @Test func matchesDeclinedNames() {
        #expect(IngredientMatcher.bestMatch(for: "яйце", in: Self.catalog)?.id == 1)
        #expect(IngredientMatcher.bestMatch(for: "курячого філе", in: Self.catalog)?.id == 2)
        #expect(IngredientMatcher.bestMatch(for: "mléka", in: Self.catalog)?.id == 3)
        #expect(IngredientMatcher.bestMatch(for: "шафран", in: Self.catalog) == nil)
    }

    @Test func parsesAWholeRecipe() {
        let lines = ["Омлет на молоці", "Інгредієнти:", "3 яйця", "Молоко 100 мл", "Масло 10 г", "сіль за смаком",
                     "Приготування", "1. Збити яйця з молоком і сіллю.", "2. Вилити на розігріту сковороду з маслом."]
        let recipe = RecipeTextParser.parse(lines: lines, catalog: Self.catalog)
        #expect(recipe.title == "Омлет на молоці")
        #expect(recipe.ingredients.count == 4)
        #expect(recipe.ingredients.map(\.productID) == [1, 3, 4, nil])
        #expect(recipe.ingredients[0].quantity == 3)
        #expect(recipe.ingredients[1].quantity == 100)
        #expect(recipe.instructions.hasPrefix("1. Збити"))
        #expect(recipe.outcome == .success)
    }

    @Test func convertsGramsToPiecesWithUnitWeight() throws {
        let line = try #require(RecipeTextParser.parseIngredient("яйця 120 г"))
        #expect(RecipeTextParser.convert(line, to: Self.catalog[0]) == 3)
    }
}

/// Everything that switches the global interface language runs here, one test at a time.
@Suite(.serialized)
struct LocalizationTests {
    @Test func shoppingListTextHasLinesAndTotal() {
        let order = Order(id: 1, dishes: [], items: [
            ShoppingItem(productID: 1, quantityNeeded: 12, packageCount: 2, quantityToBuy: 20, unitPriceSnapshot: 69, lineTotalSnapshot: 138, checked: true),
            ShoppingItem(productID: 3, quantityNeeded: 150, packageCount: 1, quantityToBuy: 1000, unitPriceSnapshot: nil, lineTotalSnapshot: nil),
        ])
        Localization.setLanguage(.uk)
        let text = ShoppingListText.make(order: order, products: Fixture.products)
        #expect(text.contains("✓ Vejce M (Tesco) — 2 × 10 шт, 138 Kč"))
        #expect(text.contains("• Rýže dlouhozrnná — 1 × 1 кг"))
        #expect(text.contains("Разом ≈ 138 Kč"))
        #expect(!ShoppingListText.make(order: order, products: Fixture.products, includeChecked: false).contains("Vejce"))
        let withUnlinked = ShoppingListText.make(order: order, products: Fixture.products,
                                                 unlinked: [UnlinkedNeed(name: "кріп", quantity: 20, unitNote: "г"), UnlinkedNeed(name: "сіль", quantity: 0)])
        #expect(withUnlinked.contains("Без товару (знайти в Tesco):\n? кріп — 20 г\n? сіль\n"))
        Localization.setLanguage(.system)
    }

    private func keys(_ code: String) throws -> Set<String> {
        let url = try #require(Bundle.module.url(forResource: "Localizable", withExtension: "strings", subdirectory: nil, localization: code))
        let dictionary = try #require(NSDictionary(contentsOf: url) as? [String: String])
        return Set(dictionary.keys)
    }

    @Test func localizationIsComplete() throws {
        let uk = try keys("uk")
        #expect(uk.count > 200)
        #expect(try keys("ru") == uk)
        #expect(try keys("en") == uk)
    }

    @Test func languageSwitchesAtRuntimeAndPlurals() {
        Localization.setLanguage(.en)
        #expect(L("nutriplan.tab.plan") == "Week")
        #expect(LPlural("nutriplan.plural.ingredients", 1) == "1 ingredient")
        Localization.setLanguage(.uk)
        #expect(L("nutriplan.tab.plan") == "Тиждень")
        #expect(LPlural("nutriplan.plural.ingredients", 3) == "3 інгредієнти")
        #expect(LPlural("nutriplan.plural.ingredients", 11) == "11 інгредієнтів")
        #expect(Format.quantity(1500, .weight) == "1,5 кг")
        #expect(Format.quantity(250, .weight) == "250 г")
        Localization.setLanguage(.system)
    }

    @Test func decimalInput() {
        #expect(Format.parseDecimal("1,5") == 1.5)
        #expect(Format.parseDecimal(" 2.25 ") == 2.25)
        #expect(Format.parseDecimal("") == nil)
        #expect(Format.parseDecimal("abc") == nil)
    }
}
