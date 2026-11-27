#if DEBUG
import Foundation
import NutriPlanCore
import NutriPlanStorage

/// Launch arguments for checking screens in the simulator (DEBUG builds only):
/// `-nutriplanSeedDemo YES` adds the sample catalog, recipes, a draft and two orders;
/// `-nutriplanLanguage en|ru|uk`; `-nutriplanRoute <route>` (standalone app) opens a screen.
public enum DebugLaunch {
    public static func prepare(defaults: UserDefaults, storage: URL) {
        let args = UserDefaults.standard
        if let language = args.string(forKey: "nutriplanLanguage") {
            defaults.set(language, forKey: SettingKey.language)
        }
        guard args.bool(forKey: "nutriplanSeedDemo"), let store = try? NutriStore(directory: storage) else { return }
        try? store.addSampleData()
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
}
#endif
