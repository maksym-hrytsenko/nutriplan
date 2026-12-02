#if DEBUG
import Foundation
import NutriPlanCore
import NutriPlanStorage
import PocketKit

/// Launch arguments for checking screens in the simulator (DEBUG builds only):
/// `-nutriplanSeedDemo YES` adds the sample catalog, recipes, a draft, two orders and a week of
/// food diary; `-nutriplanMockAI YES` turns on the AI test mode (canned answers, no requests);
/// `-nutriplanLanguage en|ru|uk`; `-nutriplanRoute <route>` (standalone app) opens a screen.
public enum DebugLaunch {
    /// `-nutriplanEstimate "<text>"`: opens "add food" and estimates the text (with the test mode, no cost).
    @MainActor
    public static func afterLaunch(context: ModuleContext) {
        guard let text = UserDefaults.standard.string(forKey: "nutriplanEstimate") else { return }
        let diary = NutriPlanRuntime.model(for: context).diary
        diary.showAddFood = true
        diary.estimate(photo: nil, text: text)
    }

    public static func prepare(defaults: UserDefaults, storage: URL) {
        let args = UserDefaults.standard
        if let language = args.string(forKey: "nutriplanLanguage") {
            defaults.set(language, forKey: SettingKey.language)
        }
        if args.object(forKey: "nutriplanMockAI") != nil {
            defaults.set(args.bool(forKey: "nutriplanMockAI"), forKey: DiaryKey.mockAI)
        }
        guard args.bool(forKey: "nutriplanSeedDemo"), let store = try? NutriStore(directory: storage) else { return }
        try? store.addSampleData()
        seedDiary(store)
        guard let library = try? store.load(), library.orders.isEmpty else { return }
        let recipes = library.recipesByID, products = library.productsByID
        let ids = library.recipes.map(\.id)
        guard ids.count >= 3 else { return }
        let past = [PlannedDish(recipeID: ids[0], times: 2), PlannedDish(recipeID: ids[2], times: 3)]
        _ = try? store.createOrder(dishes: past, items: ShoppingCalculator.consolidate(dishes: past, recipes: recipes, products: products),
                                   date: Date().addingTimeInterval(-8 * 86_400))
        let current = [PlannedDish(recipeID: ids[1], times: 3), PlannedDish(recipeID: ids[2], times: 2)]
        var items = ShoppingCalculator.consolidate(dishes: current, recipes: recipes, products: products)
        for index in items.indices where index % 3 == 0 { items[index].checked = true }
        _ = try? store.createOrder(dishes: current, items: items, date: Date().addingTimeInterval(-86_400))
        let draft = [PlannedDish(recipeID: ids[0], times: 3), PlannedDish(recipeID: ids[1], times: 2)]
        defaults.set(try? JSONEncoder().encode(draft), forKey: SettingKey.draft)
    }

    /// A varied week of meals from the food base, so gauges and trends have something to show.
    private static func seedDiary(_ store: NutriStore) {
        guard (try? store.allDiaryEntries().isEmpty) ?? false else { return }
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        func item(_ key: String, _ grams: Double) -> DiaryItem? { FoodBase.food(key)?.item(grams: grams) }
        let days: [[(Meal, Double, String, [(String, Double)])]] = [
            [(.breakfast, 8, "Вівсянка з бананом", [("oatmeal_cooked", 250), ("banana", 120)]),
             (.lunch, 13, "Курка з рисом і броколі", [("chicken_breast", 150), ("rice_white_cooked", 180), ("broccoli", 120), ("oil_olive", 8)]),
             (.snack, 16, "Яблуко", [("apple", 180)]),
             (.dinner, 19, "Омлет із сиром", [("egg_fried", 92), ("cheese_edam", 30), ("bread_wholewheat", 60), ("tomato", 120)])],
            [(.breakfast, 8, "Бутерброди з шинкою", [("bread_white", 60), ("ham", 40), ("butter", 10)]),
             (.lunch, 13, "Піца", [("pizza", 300)]),
             (.snack, 17, "Шоколад", [("chocolate_milk", 50)]),
             (.dinner, 20, "Сосиски з картоплею фрі", [("sausage", 100), ("fries", 150), ("ketchup", 30)])],
        ]
        for offset in 0..<7 {
            guard let day = calendar.date(byAdding: .day, value: -offset, to: today) else { continue }
            let plan = days[offset % 2]
            for (meal, hour, title, parts) in plan {
                // Today only until the current hour, so the day looks in progress.
                if offset == 0, Double(calendar.component(.hour, from: Date())) < hour { continue }
                let date = day.addingTimeInterval(hour * 3600)
                _ = try? store.save(DiaryEntry(eatenAt: date, meal: meal, title: title, items: parts.compactMap { item($0.0, $0.1) }))
            }
            for (hour, key, ml) in [(9.0, "coffee", 250.0), (11, "water", 500), (15, "water", 330), (18, offset % 2 == 0 ? "tea_green" : "cola", 330)] {
                if offset == 0, Double(calendar.component(.hour, from: Date())) < hour { continue }
                guard let drink = FoodBase.food(key) else { continue }
                _ = try? store.save(DiaryEntry(eatenAt: day.addingTimeInterval(hour * 3600), meal: .drinks, title: drink.name, items: [drink.item(grams: ml)]))
            }
        }
    }
}
#endif
