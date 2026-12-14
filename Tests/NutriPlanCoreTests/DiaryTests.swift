import Foundation
import Testing
@testable import NutriPlanCore

struct FoodBaseTests {
    @Test func baseIsCompleteAndTranslated() throws {
        let foods = FoodBase.foods
        #expect(foods.count >= 100)
        #expect(Set(foods.map(\.key)).count == foods.count)
        for food in foods {
            #expect(food.per100[.kcal] != nil, "\(food.key) has no energy")
            #expect(["uk", "ru", "en", "cs"].allSatisfy { !(food.names[$0] ?? "").isEmpty }, "\(food.key) misses a name")
            #expect((1...4).contains(food.nova))
            #expect(food.portionGrams > 0)
            if food.drink { #expect((food.per100[.fluid] ?? 0) > 60, "\(food.key) has no fluid") }
        }
        let coffee = try #require(FoodBase.food("coffee"))
        #expect(coffee.per100[.caffeine] == 40)
        #expect(FoodBase.food("cola")?.per100[.addedSugars] == FoodBase.food("cola")?.per100[.sugars])
        #expect(FoodBase.food("apple")?.per100[.addedSugars] == 0)
        #expect(FoodBase.food("beer").map { $0.per100[.alcohol] ?? 0 } ?? 0 > 3)
        #expect(FoodBase.source.contains("USDA"))
    }

    @Test func searchFindsFoodsInEveryLanguage() {
        #expect(FoodBase.search("яблуко").first?.key == "apple")
        #expect(FoodBase.search("jablko").first?.key == "apple")
        #expect(FoodBase.search("гречка").first?.key == "buckwheat_cooked")
        #expect(FoodBase.bestMatch("хліба")?.group == "grains")
        #expect(FoodBase.bestMatch("зовсім невідома штука") == nil)
        #expect(FoodBase.bestMatch("яйця")?.group == "eggs")
        #expect(FoodBase.sameWord("молока", "молоко"))
        #expect(!FoodBase.sameWord("гречка", "греческий"))
    }
}

struct NutrientsAndTargetsTests {
    @Test func unknownIsNotZero() throws {
        var a = Nutrients([.kcal: 100, .salt: 1])
        let b = Nutrients([.kcal: 50, .fiber: 3])
        let sum = a + b
        #expect(sum[.kcal] == 150)
        #expect(sum[.salt] == 1)
        #expect(sum[.fiber] == 3)
        #expect(sum[.sugars] == nil)
        a[.kcal] = -5
        #expect(a[.kcal] == 0)
        let decoded = Nutrients(jsonString: sum.jsonString)
        #expect(decoded == sum)
        #expect(Nutrients([.kcal: 200]).scaled(0.5)[.kcal] == 100)
    }

    private var june2026: Date { DateComponents(calendar: .current, year: 2026, month: 6, day: 1).date! }

    @Test func energyFollowsMifflinAndNeverGoesTooLow() {
        let man = NutritionProfile(sex: .male, birthYear: 1996, heightCm: 180, weightKg: 80, activity: .light, goal: .maintain, isSet: true)
        #expect(abs(man.restingEnergy(on: june2026) - 1780) < 0.01)
        #expect(abs(Targets.energy(man, on: june2026).goal - 2848) < 0.01)
        var losing = man
        losing.goal = .lose
        #expect(abs(Targets.energy(losing, on: june2026).goal - (2848 - 427.2)) < 0.01)
        var gaining = man
        gaining.goal = .gain
        #expect(abs(Targets.energy(gaining, on: june2026).goal - (2848 + 284.8)) < 0.01)
        // A small, older, sedentary woman aiming to lose: the floor of 1200 kcal holds.
        let small = NutritionProfile(sex: .female, birthYear: 1966, heightCm: 150, weightKg: 40, activity: .sedentary, goal: .lose)
        #expect(Targets.energy(small, on: june2026).goal == 1200)
    }

    @Test func referencesComeFromTheGuidelines() throws {
        let young = NutritionProfile(sex: .female, birthYear: 2004, heightCm: 165, weightKg: 60)
        let t = Targets.all(young, on: june2026)
        #expect(t[.salt]?.high == 5)
        #expect(t[.fiber]?.low == 25)
        #expect(t[.iron]?.low == 16)
        #expect(t[.calcium]?.low == 1000)
        #expect(t[.caffeine]?.high == 400)
        #expect(t[.fruitVeg]?.low == 400)
        #expect(t[.fluid]?.reference == 1600)
        #expect(abs((t[.protein]?.low ?? 0) - 0.83 * 60) < 0.001)
        let kcal = try #require(t[.kcal]?.reference)
        #expect(abs((t[.saturatedFat]?.high ?? 0) - kcal * 0.1 / 9) < 0.001)
        #expect(abs((t[.sugars]?.high ?? 0) - kcal * 0.1 / 4) < 0.001)
    }
}

struct DiaryRulesTests {
    private let targets = Targets.all(NutritionProfile(sex: .male, birthYear: 1990, heightCm: 180, weightKg: 75, activity: .light))

    private func entry(_ items: [DiaryItem], meal: Meal = .lunch) -> DiaryEntry {
        DiaryEntry(eatenAt: Date(), meal: meal, title: "x", items: items)
    }

    @Test func totalsKeepTrackOfMissingData() throws {
        let soup = DiaryItem(name: "soup", grams: 300, per100: Nutrients([.kcal: 50, .salt: 1]), nova: 3, fruitVeg: true, source: .photo)
        let bread = DiaryItem(name: "bread", grams: 100, per100: FoodBase.food("bread_white")!.per100, nova: 3, source: .database)
        let water = FoodBase.food("water")!.item(grams: 500)
        let totals = DiaryRules.totals(of: [entry([soup, bread]), entry([water], meal: .drinks)], day: Date())
        #expect(totals.entryCount == 2)
        #expect(totals.foodEntryCount == 1)
        let expectedSalt = 3 + (bread.nutrients[.salt] ?? 0) + (water.nutrients[.salt] ?? 0)
        #expect(abs((totals.value(.salt) ?? 0) - expectedSalt) < 0.001)
        #expect(totals.isPartial(.fiber))   // the soup has no fibre value
        #expect(totals.value(.fruitVeg) == 300)
        #expect((totals.value(.fluid) ?? 0) > 490)
        #expect(totals.value(.alcohol) == 0)
        #expect(totals.value(.ultraProcessed) == 0)
        let gauges = DiaryRules.gauges(totals, targets: targets)
        #expect(gauges.first { $0.metric == .salt }?.zone == .normal)
    }

    @Test func waterFromOtherAppsAddsToDrinksOnly() {
        let water = FoodBase.food("water")!.item(grams: 500)
        let drink = DiaryEntry(eatenAt: Date(), meal: .drinks, title: "water", items: [water])
        let own = DiaryRules.totals(of: [drink], day: Date())
        let shared = DiaryRules.totals(of: [drink], day: Date(), otherAppsFluid: 750)
        #expect(abs((shared.value(.fluid) ?? 0) - (own.value(.fluid) ?? 0) - 750) < 0.001)
        #expect(shared.value(.kcal) == own.value(.kcal))
        #expect(DiaryRules.totals(of: [], day: Date(), otherAppsFluid: 300).value(.fluid) == 300)
        #expect(DiaryRules.totals(of: [], day: Date()).value(.fluid) == nil)
    }

    @Test func zonesAndHints() {
        let salty = DiaryItem(name: "chips", grams: 300, per100: Nutrients([.kcal: 536, .salt: 2, .addedSugars: 0, .fiber: 4]), nova: 4)
        let totals = DiaryRules.totals(of: [entry([salty])], day: Date())
        let gauges = DiaryRules.gauges(totals, targets: targets)
        #expect(gauges.first { $0.metric == .salt }?.zone == .high)
        #expect(gauges.first { $0.metric == .fiber }?.zone == .low)
        let during = DiaryRules.suggestions(gauges, dayIsOver: false)
        #expect(during.first?.metric == .salt)
        #expect(!during.contains { $0.metric == .fiber })     // "too little" waits for the end of the day
        #expect(during.contains { $0.metric == .fluid })      // except drinks
        let evening = DiaryRules.suggestions(gauges, dayIsOver: true, limit: 10)
        #expect(evening.contains { $0.metric == .fiber })
        #expect(evening.allSatisfy { !L($0.key).isEmpty && L($0.key) != $0.key })
    }

    @Test func qualityIndexRewardsABalancedDay() throws {
        let kcal = try #require(targets[.kcal]?.reference)
        // One balanced "day" item scaled to the energy goal.
        let balanced = DiaryItem(name: "balanced", grams: 100, per100: Nutrients([
            .kcal: kcal, .protein: 100, .saturatedFat: kcal * 0.07 / 9, .addedSugars: kcal * 0.03 / 4, .salt: 4, .fiber: 30,
        ]), nova: 1, fruitVeg: false)
        let veg = DiaryItem(name: "veg", grams: 450, per100: Nutrients([.kcal: 0]), nova: 1, fruitVeg: true)
        let water = FoodBase.food("water")!.item(grams: 2500)
        let good = DiaryRules.totals(of: [entry([balanced, veg]), entry([water], meal: .drinks)], day: Date())
        let goodIndex = DiaryRules.qualityIndex(good, targets: targets)
        #expect(goodIndex.score == 100)
        #expect(goodIndex.components.count == QualityIndex.maxComponents)

        let junk = DiaryItem(name: "junk", grams: 100, per100: Nutrients([
            .kcal: kcal * 1.4, .protein: 20, .saturatedFat: kcal * 0.2 / 9, .addedSugars: kcal * 0.2 / 4, .salt: 11, .fiber: 5, .alcohol: 40,
        ]), nova: 4)
        let bad = DiaryRules.totals(of: [entry([junk])], day: Date())
        let badScore = try #require(DiaryRules.qualityIndex(bad, targets: targets).score)
        #expect(badScore < 20)
        #expect(DiaryRules.qualityIndex(DayTotals(day: Date()), targets: targets).score == nil)
        // During the day only the limits count: an unfinished day is not punished for what is still to come.
        let morning = DiaryRules.qualityIndex(DiaryRules.totals(of: [entry([balanced])], day: Date()), targets: targets, dayIsOver: false)
        #expect(Set(morning.components.map(\.metric)) == [.saturatedFat, .sugars, .salt, .ultraProcessed, .alcohol])
        #expect(morning.score == 100)
        #expect(DiaryRules.averageScore([good, bad, DayTotals(day: Date())], targets: targets) == (100 + badScore + 1) / 2)
    }

    @Test func recipePortionsUseLinkedProducts() throws {
        let eggs = Product(id: 1, nameCZ: "Vejce M", measureDomain: .count, packageSize: 10, avgUnitWeightG: 55, priceCZK: 69,
                           caloriesPer100: 143, proteinPer100: 13, fatPer100: 10, carbsPer100: 1)
        let recipe = Recipe(id: 5, title: "Омлет", ingredients: [
            RecipeIngredient(productID: 1, nameRaw: "яйця", quantity: 8),
            RecipeIngredient(nameRaw: "сіль", quantity: 2),
        ], servings: 4)
        let items = DiaryRules.recipeItems(recipe, products: [1: eggs], portions: 1)
        #expect(items.count == 1)
        #expect(items[0].grams == 110)
        #expect(items[0].source == .recipe)
        #expect(abs((DiaryRules.portionKcal(recipe, products: [1: eggs]) ?? 0) - 157.3) < 0.001)
        #expect(abs((DiaryRules.portionCost(recipe, products: [1: eggs]) ?? 0) - 13.8) < 0.001)
    }

    @Test func entriesRoundTripInBackups() throws {
        let item = FoodBase.food("apple")!.item()
        let entry = DiaryEntry(id: 3, eatenAt: Date(timeIntervalSince1970: 1_800_000_000), meal: .snack, title: "Яблуко", note: "зелене",
                               items: [item], favorite: true, createdAt: Date(timeIntervalSince1970: 1_800_000_100))
        let backup = Backup(library: Library(), diary: [entry])
        let decoded = try Backup.decode(try backup.encoded())
        #expect(decoded.diary == [entry])
        let old = try JSONSerialization.data(withJSONObject: ["format": "nutriplan-backup", "version": 1, "exported_at": "2026-11-01T10:00:00Z",
                                                              "library": ["products": [], "recipes": [], "orders": [], "analyses": []]])
        #expect(try Backup.decode(old).diary == nil)
        #expect(entry.accuracy == .database)
        #expect(entry.repeated(at: Date(), meal: .lunch).id == 0)
    }
}

struct FoodAITests {
    private func json(_ body: [String: Any]) throws -> [String: Any] {
        let request = try ClaudeAPI.request(apiKey: "test-key", body: body)
        return try #require(try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any])
    }

    @Test func requestsAreCheapAndCacheable() throws {
        let haiku = FoodAI.body(model: .haiku55, imageJPEG: nil, text: "два яйця", language: "uk")
        let request = try ClaudeAPI.request(apiKey: "test-key", body: haiku)
        #expect(request.value(forHTTPHeaderField: "anthropic-version") == "2026-10-21")
        #expect(request.value(forHTTPHeaderField: "anthropic-beta") == nil)   // Haiku 5.5 has no server-side fallback
        let body = try json(haiku)
        #expect(body["model"] as? String == "claude-haiku-5-5")
        #expect(body["fallbacks"] == nil)
        for key in ["temperature", "top_p", "top_k"] { #expect(body[key] == nil) }
        let config = try #require(body["output_config"] as? [String: Any])
        #expect(config["effort"] as? String == "low")
        #expect((config["format"] as? [String: Any])?["type"] as? String == "json_schema")
        let system = try #require(body["system"] as? String)
        #expect(!system.contains("pasta_cooked") && !system.contains("base_key"))   // no food base list: the model's own values
        #expect(!(String(decoding: request.httpBody ?? Data(), as: UTF8.self)).contains("cache_control"))
        let user = try #require(((body["messages"] as? [[String: Any]])?.first?["content"] as? [[String: Any]])?.last?["text"] as? String)
        #expect(user.contains("два яйця"))

        let opus = try json(FoodAI.body(model: .opus55, imageJPEG: Data([0xFF, 0xD8]), text: nil, language: "en"))
        #expect(opus["fallbacks"] as? String == "default")
        #expect((opus["output_config"] as? [String: Any])?["effort"] as? String == "medium")
        let content = try #require((opus["messages"] as? [[String: Any]])?.first?["content"] as? [[String: Any]])
        #expect(content.first?["type"] as? String == "image")
    }

    @Test func schemaIsClosedEverywhere() {
        func check(_ node: Any) {
            guard let object = node as? [String: Any] else {
                (node as? [Any])?.forEach(check)
                return
            }
            if object["type"] as? String == "object" {
                #expect(object["additionalProperties"] as? Bool == false)
                let properties = Set((object["properties"] as? [String: Any] ?? [:]).keys)
                #expect(Set(object["required"] as? [String] ?? []) == properties)
            }
            object.values.forEach(check)
        }
        check(FoodAI.schema)
    }

    @Test func parsesVariantsWithTheModelsOwnValues() throws {
        let estimate = try FoodAI.parseAnswer(FoodAI.mockAnswer(photo: true), source: .photo)
        #expect(estimate.variants.count == 3)
        #expect(estimate.variants.map(\.probability) == estimate.variants.map(\.probability).sorted(by: >))
        #expect(estimate.questions.count == 1)
        let top = try #require(estimate.variants.first)
        let pasta = try #require(top.items.first)
        // The model's values as they are, nothing swapped for the food base.
        #expect(pasta.item.foodKey == nil && pasta.item.name == "Макарони варені")
        #expect(pasta.item.per100[.kcal] == 158)
        #expect(pasta.item.source == .photo)
        #expect(top.kcalRange.lowerBound < top.kcal && top.kcal < top.kcalRange.upperBound)
        let sauce = try #require(top.items.first { $0.item.name == "Томатний соус" })
        #expect(sauce.item.per100[.salt] == 0.9)
        #expect(sauce.item.per100[.fluid] == nil)
        #expect(!estimate.isUncertain)

        let text = try FoodAI.parseAnswer(FoodAI.mockAnswer(photo: false), source: .text)
        #expect(text.variants.first?.items.count == 5)
        #expect(text.variants.first?.items.contains { $0.item.drink && ($0.item.per100[.caffeine] ?? 0) > 0 } == true)
    }

    @Test func reviewEditsScaleAnItem() throws {
        var pastry = DiaryItem(name: "Трубочки", grams: 200, source: .text)
        pastry.per100[.kcal] = 240
        let part = FoodEstimate.Item(item: pastry, gramsMin: 160, gramsMax: 240)
        let smaller = part.withGrams(100)
        #expect(smaller.item.grams == 100 && smaller.item.kcal == 240)
        #expect(smaller.gramsMin == 100 && smaller.gramsMax == 100)
        #expect(part.withGrams(-5).item.grams == 0)
        var variant = FoodEstimate.Variant(id: 0, title: "x", probability: 1, items: [part, smaller])
        #expect(variant.kcal == 720)
        variant.items.remove(at: 0)
        #expect(variant.kcal == 240)
    }

    @Test func normalizesAndRejectsBadAnswers() throws {
        let answer = """
        Here you go: {"variants": [
          {"title": "A", "probability": 0.9, "items": [{"name": "x", "base_key": "nope", "grams": 100, "grams_min": 150, "grams_max": 50,
            "per100": {"kcal": 100}, "nova": 9, "fruit_veg": false, "drink": false}]},
          {"title": "B", "probability": 0.6, "items": [{"name": "y", "base_key": null, "grams": 0, "per100": {}}]},
          {"title": "", "probability": 0.6, "items": [{"name": "z", "grams": 50, "per100": {"kcal": null}}]}
        ], "questions": ["", "Q?"]}
        """
        let estimate = try FoodAI.parseAnswer(answer, source: .text)
        #expect(estimate.variants.count == 2)                       // B has no usable item
        #expect(abs(estimate.variants.reduce(0) { $0 + $1.probability } - 1) < 1e-9)
        #expect(estimate.variants[0].items[0].item.nova == 4)
        #expect(estimate.variants[0].items[0].gramsMin == 100)
        #expect(estimate.variants[1].title == "z")
        #expect(estimate.variants[1].items[0].item.per100[.kcal] == nil)
        #expect(estimate.questions == ["Q?"])
        #expect(throws: ClaudeAPI.APIError.badJSON) { try FoodAI.parseAnswer("no json", source: .text) }
        #expect(try FoodAI.parseAnswer(#"{"variants": [], "questions": ["Що це?"]}"#, source: .photo).isUncertain)
    }

    @Test func responsesUsageAndCost() throws {
        let answer = FoodAI.mockAnswer(photo: false)
        let data = try JSONSerialization.data(withJSONObject: [
            "stop_reason": "end_turn",
            "content": [["type": "thinking", "thinking": ""], ["type": "text", "text": answer]],
            "usage": ["input_tokens": 1000, "output_tokens": 500, "cache_read_input_tokens": 3000, "cache_creation_input_tokens": 0],
        ])
        let result = try FoodAI.parseResponse(status: 200, data: data, source: .text)
        #expect(result.usage == TokenUsage(input: 1000, output: 500, cacheRead: 3000))
        #expect(abs(result.usage.cost(.haiku55) - (1000 * 0.1 + 500 * 0.5 + 3000 * 0.01) / 1_000_000) < 1e-12)
        #expect(abs(result.usage.cost(.opus55) - (1000 * 4 + 500 * 20 + 3000 * 0.2) / 1_000_000) < 1e-12)
        let refusal = try JSONSerialization.data(withJSONObject: ["stop_reason": "refusal", "content": []])
        #expect(throws: ClaudeAPI.APIError.refusal) { try FoodAI.parseResponse(status: 200, data: refusal, source: .text) }
    }

    @Test func cacheKeysDependOnModelAndInput() {
        let a = FoodAI.cacheKey(model: .haiku55, imageJPEG: nil, text: "Два яйця ")
        #expect(a == FoodAI.cacheKey(model: .haiku55, imageJPEG: nil, text: "два яйця"))
        #expect(a != FoodAI.cacheKey(model: .opus55, imageJPEG: nil, text: "два яйця"))
        #expect(a != FoodAI.cacheKey(model: .haiku55, imageJPEG: Data([1]), text: "два яйця"))
        #expect(a.count == 64)
    }
}

struct FoodTextParserTests {
    @Test func parsesEverydayDescriptions() throws {
        let items = FoodTextParser.parse("дві скибки хліба, сир 30г, огірок, чай із цукром")
        #expect(items.map(\.foodKey) == ["bread_white", "cheese_edam", "cucumber", "tea_black", "sugar"])
        #expect(items[0].grams == 60)
        #expect(items[1].grams == 30)
        #expect(items[2].grams == 150)
        #expect(items[3].drink && items[3].name == FoodBase.food("tea_black")?.name)   // the food's name, no repeat of the phrase
        #expect(items.allSatisfy { $0.source == .text })
    }

    @Test func unitsAndUnknownFoodsGetAnApproximateValue() {
        let items = FoodTextParser.parse("склянка молока; 1,5 кг кавуна\nщось дивне 200 г, якийсь напій 300 мл, сироп")
        #expect(items.count == 5)
        #expect(items[0].foodKey?.hasPrefix("milk") == true)
        #expect(items[0].grams == 250)
        #expect(items[1].foodKey == "watermelon")
        #expect(items[1].grams == 1500)
        #expect(items[2].foodKey == nil && items[2].grams == 200 && items[2].per100[.kcal] == 200 && items[2].name.hasSuffix("≈"))
        #expect(items[3].drink && items[3].per100[.kcal] == 40)
        #expect(items[4].foodKey != "cheese_edam")
        #expect(items.allSatisfy { !$0.per100.isEmpty })
        #expect(FoodTextParser.parse("  ,  ").isEmpty)
    }

    /// A dictated description without commas, as typed on the phone.
    @Test func dictatedMealIsSplitIntoFoodsWithNutrients() {
        let text = "Я з'їв 2 бутерброди з ковбасою сиром і песто 1 круасан з шоколадом пів літра кофе з молоком з 1 ложкою цукру молоко протеїн трохи йогурт з горіхами кеш'ю"
        let parsed = FoodTextParser.parseDetailed(text)
        let keys = parsed.items.map(\.foodKey)
        #expect(parsed.unknown.isEmpty)
        #expect(parsed.items.allSatisfy { !$0.per100.isEmpty })
        #expect(keys.starts(with: ["bread_white", "bologna", "cheese_edam"]))
        #expect(parsed.items[0].grams == 60 && parsed.items[1].grams == 40 && parsed.items[2].grams == 40)
        #expect(keys.contains("pesto") && keys.contains("croissant") && keys.contains("chocolate_milk"))
        let coffee = parsed.items.first { $0.foodKey == "coffee" }
        #expect(coffee?.grams == 500)
        #expect(parsed.items.first { $0.foodKey == "sugar" }?.grams == 15)
        #expect(parsed.items.first { $0.foodKey?.hasPrefix("yogurt") == true }?.grams == 75)
        #expect(keys.filter { $0 == "cashews" }.count == 1 && !keys.contains("walnuts"))
    }

    /// The description from the phone (4 Dec 2026) that was split badly: fillings joined by "та"
    /// stay with their dish, "грамів 60" is 60 g, "кава" is coffee, "протеїн в молоці" is a shake.
    @Test func breakfastIsSplitIntoComponents() throws {
        let text = "2 бутерброди з ковбасою сиром та соусом песто хлоп'я десь грамів 60 з йогуртом та горіхами кеш'ю кава пів літри з молоком та протеїну в молоці 4 трубочки солодке"
        let parsed = FoodTextParser.parseDetailed(text)
        #expect(parsed.unknown.isEmpty)
        let items = parsed.items
        let keys = items.map { $0.foodKey ?? "" }
        try #require(keys.count == 12, "\(zip(keys, zip(items.map(\.grams), items.map(\.name))).map { "\($0.0) \($0.1.0) \($0.1.1)" })")
        #expect(Array(keys.prefix(4)) == ["bread_white", "bologna", "cheese_edam", "pesto"])
        #expect(items[0].name == FoodBase.food("bread_white")?.name)
        #expect(items[0].grams == 60 && items[1].grams == 40 && items[2].grams == 40 && items[3].grams == 30)
        #expect(keys[4] == "cornflakes" && items[4].grams == 60)
        #expect(keys[5].hasPrefix("yogurt") && keys[6] == "cashews" && items[6].grams == 30)
        #expect(keys[7] == "coffee" && items[7].grams == 500 && items[7].drink)
        #expect(keys[8].hasPrefix("milk") && items[8].grams == 50)
        #expect(keys[9] == "protein_powder" && items[9].grams == 30)
        #expect(keys[10].hasPrefix("milk") && items[10].grams == 250)
        #expect(keys[11] == "pastry_cream" && items[11].grams == 200)
        #expect(items.allSatisfy { !$0.per100.isEmpty && $0.source == .text })
        #expect(!keys.contains("watermelon"))
    }

    @Test func amountAfterTheUnitAndFillingsAfterAnd() {
        let flakes = FoodTextParser.parse("пластівці грамів 60 з молоком")
        #expect(flakes.map(\.foodKey) == ["cornflakes", "milk_low"] || flakes.map(\.foodKey) == ["cornflakes", "milk_whole"])
        #expect(flakes.first?.grams == 60)
        // "та ковбасою" is a filling of the sandwich; the banana after the comma is a food of its own.
        let sandwich = FoodTextParser.parse("бутерброд з сиром та ковбасою, банан")
        #expect(sandwich.map(\.foodKey) == ["bread_white", "cheese_edam", "bologna", "banana"])
    }

    @Test func brandsAreLeftForTheOnlineLookup() throws {
        let parsed = FoodTextParser.parseDetailed("Tatranky 40 г, 2 хлопці Snickers")
        #expect(parsed.items.count == 2 && parsed.unknown.count == 2)
        let tatranky = parsed.unknown[0]
        #expect(tatranky.query == "tatranky" && tatranky.hasAmount && tatranky.grams == 40 && tatranky.hint == nil)
        #expect(parsed.items[0].per100.isEmpty)
        let cereal = parsed.unknown[1]
        #expect(cereal.query == "snickers" && cereal.hint == "Breakfast cereal flakes" && !cereal.hasAmount && cereal.count == 2)
        #expect(parsed.items[1].foodKey == "cornflakes")

        var product = DiaryItem(name: "Snickers Cereal (Mars)", grams: 30, source: .label)
        product.per100[.kcal] = 420
        let resolved = FoodTextParser.resolve(cereal, with: product)
        #expect(resolved.grams == 60 && resolved.per100[.kcal] == 420 && resolved.source == .label)
        #expect(resolved.name == "2 хлопці Snickers — Snickers Cereal (Mars)")
        product.grams = 400 // a whole package is not a serving
        #expect(FoodTextParser.resolve(cereal, with: product).grams == 200)
        #expect(FoodTextParser.resolve(tatranky, with: product).grams == 40)
        #expect(FoodTextParser.approximate(parsed.items[0]).per100[.kcal] == 200)
    }
}

struct UserFoodTests {
    private func food(_ name: String, kcal: Double, portion: Double = 100) -> UserFood {
        var per100 = Nutrients()
        per100[.kcal] = kcal
        return UserFood(id: 7, name: name, per100: per100, portionGrams: portion, origin: .label)
    }

    @Test func ownFoodsWinOverTheBaseAndAreLookedUpNoMore() {
        let own = [food("Хліб", kcal: 230, portion: 40), food("Хлопці Snickers", kcal: 410, portion: 30)]
        let parsed = FoodTextParser.parseDetailed("2 скибки хліба, 2 хлопці Snickers, кімчі", userFoods: own.map(\.baseFood))
        #expect(parsed.items[0].foodKey == "user:7" && parsed.items[0].grams == 80 && parsed.items[0].source == .label)
        #expect(parsed.items[1].per100[.kcal] == 410 && parsed.items[1].grams == 60)
        // Only the part nothing knows is left for Open Food Facts or the AI, under its food words.
        #expect(parsed.unknown.count == 1 && !parsed.unknown[0].brand && parsed.unknown[0].name == "кімчі")
        #expect(FoodTextParser.parse("кімчі").first?.per100[.kcal] == 200)
    }

    @Test func aiComponentsCombineIntoOneFood() throws {
        var bread = DiaryItem(name: "хліб", grams: 60, source: .text)
        bread.per100[.kcal] = 250
        bread.per100[.protein] = 9
        var ham = DiaryItem(name: "шинка", grams: 40, source: .text)
        ham.per100[.kcal] = 150
        let one = try #require(DiaryItem.combined([bread, ham], name: "Бутерброд"))
        #expect(one.grams == 100 && one.per100[.kcal] == 210)
        #expect(abs((one.per100[.protein] ?? 0) - 5.4) < 0.001)
        #expect(DiaryItem.combined([], name: "x") == nil)
    }

    @Test func readsANutritionLabel() {
        let czech = ["Výživové údaje / 100 g", "Energetická hodnota 1046 kJ / 250 kcal", "Tuky 3,2 g",
                     "z toho nasycené mastné kyseliny 0,6 g", "Sacharidy 45 g", "z toho cukry 4,1 g", "Vláknina 6 g",
                     "Bílkoviny 9,5 g", "Sůl 1,2 g"]
        let label = NutritionLabel.parse(lines: czech)
        #expect(label[.kcal] == 250 && label[.fat] == 3.2 && label[.saturatedFat] == 0.6 && label[.carbs] == 45)
        #expect(label[.sugars] == 4.1 && label[.fiber] == 6 && label[.protein] == 9.5 && label[.salt] == 1.2)

        let english = ["Nutrition per 100g", "Energy 1500kJ", "Saturated fat 2g", "Fat 10g", "Carbohydrate 60g", "Protein 7g"]
        let other = NutritionLabel.parse(lines: english)
        #expect(other[.kcal] == 359 && other[.fat] == 10 && other[.saturatedFat] == 2 && other[.protein] == 7)
        #expect(NutritionLabel.parse(lines: ["Ingredients: wheat flour, water"]).isEmpty)
    }
}

struct OpenFoodFactsTests {
    @Test func readsLabelData() throws {
        let data = try JSONSerialization.data(withJSONObject: [
            "product": [
                "product_name": "Kofola Original", "product_name_cs": "Kofola Original", "brands": "Kofola, Santa",
                "serving_quantity": 500, "product_quantity": "2000", "nova_group": 4,
                "categories_tags": ["en:beverages", "en:sodas"],
                "nutriments": ["energy-kcal_100g": 33, "carbohydrates_100g": 8.2, "sugars_100g": 8.2, "salt_100g": 0.02,
                               "caffeine_100g": 0.008, "potassium_100g": 0.01],
            ],
        ])
        let item = try #require(OpenFoodFacts.parse(data, barcode: "8593868001214"))
        #expect(item.name == "Kofola Original (Kofola)")
        #expect(item.grams == 500)
        #expect(item.drink)
        #expect(item.nova == 4)
        #expect(item.source == .label)
        #expect(abs((item.per100[.caffeine] ?? 0) - 8) < 0.001)
        #expect(abs((item.per100[.potassium] ?? 0) - 10) < 0.001)
        #expect(abs((item.per100[.fluid] ?? 0) - 91.8) < 0.001)
        #expect(item.barcode == "8593868001214")
        #expect(OpenFoodFacts.parse(Data(#"{"status": "failure"}"#.utf8), barcode: "1") == nil)
    }

    @Test func searchKeepsProductsWithEnergy() throws {
        let data = try JSONSerialization.data(withJSONObject: ["count": 2, "products": [
            ["code": "8590000000001", "product_name": "Eidam 45%", "brands": "Madeta", "serving_quantity": 30,
             "nutriments": ["energy-kcal_100g": 343, "proteins_100g": 26]],
            ["code": "8590000000002", "product_name": "No label", "nutriments": [:] as [String: Any]],
        ]])
        let items = OpenFoodFacts.parseSearch(data)
        #expect(items.count == 1)
        #expect(items[0].name == "Eidam 45% (Madeta)" && items[0].grams == 30 && items[0].per100[.kcal] == 343)
        #expect(OpenFoodFacts.searchRequest(query: " ") == nil)
        let url = try #require(OpenFoodFacts.searchRequest(query: "Madeta eidam")?.url?.absoluteString)
        #expect(url.contains("search_terms=Madeta%20eidam"))
        #expect(OpenFoodFacts.url(barcode: "123") == nil)
        #expect(OpenFoodFacts.request(barcode: "8593868001214")?.value(forHTTPHeaderField: "User-Agent") == OpenFoodFacts.userAgent)
    }
}
