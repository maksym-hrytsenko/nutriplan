import Foundation

/// How a product is measured: grams (`weight`) or pieces (`count`). Defines the unit of
/// `Product.packageSize` and of recipe quantities linked to the product (BOT_SPEC §3.1).
public enum MeasureDomain: String, Codable, CaseIterable, Sendable {
    case weight, count
}

/// A Tesco product the user actually buys (not the whole assortment).
public struct Product: Identifiable, Hashable, Codable, Sendable {
    public var id: Int64
    /// Exact Czech name as in the shop.
    public var nameCZ: String
    public var brand: String?
    public var measureDomain: MeasureDomain
    /// One package in the base unit of the domain: grams for `weight`, pieces for `count`.
    public var packageSize: Double
    /// Only for `count` products: weight of one piece in grams (nutrition aggregation).
    public var avgUnitWeightG: Double?
    /// Approximate price of one package, CZK. nil = unknown.
    public var priceCZK: Double?
    public var caloriesPer100: Double?
    public var proteinPer100: Double?
    public var fatPer100: Double?
    public var carbsPer100: Double?
    public var category: String?
    /// Local names for search and on-device matching ("яйця, eggs"). App addition.
    public var aliases: String?
    /// Direct link to the product page on the Tesco site. App addition.
    public var tescoURL: String?
    /// Hidden from lists and pickers, kept for recipes and history that reference it.
    public var archived: Bool
    public var updatedAt: Date
    /// EAN/GTIN from the package: the food diary finds the product by its barcode. App addition.
    public var barcode: String?
    /// Extended nutrition per 100 g for the food diary (fiber, sugars, saturated fat, salt). App addition.
    public var fiberPer100: Double?
    public var sugarsPer100: Double?
    public var saturatedFatPer100: Double?
    public var saltPer100: Double?

    public init(id: Int64 = 0, nameCZ: String, brand: String? = nil, measureDomain: MeasureDomain = .weight,
                packageSize: Double, avgUnitWeightG: Double? = nil, priceCZK: Double? = nil,
                caloriesPer100: Double? = nil, proteinPer100: Double? = nil, fatPer100: Double? = nil,
                carbsPer100: Double? = nil, category: String? = nil, aliases: String? = nil,
                tescoURL: String? = nil, archived: Bool = false, updatedAt: Date = Date(),
                barcode: String? = nil, fiberPer100: Double? = nil, sugarsPer100: Double? = nil,
                saturatedFatPer100: Double? = nil, saltPer100: Double? = nil) {
        self.id = id
        self.nameCZ = nameCZ
        self.brand = brand
        self.measureDomain = measureDomain
        self.packageSize = packageSize
        self.avgUnitWeightG = avgUnitWeightG
        self.priceCZK = priceCZK
        self.caloriesPer100 = caloriesPer100
        self.proteinPer100 = proteinPer100
        self.fatPer100 = fatPer100
        self.carbsPer100 = carbsPer100
        self.category = category
        self.aliases = aliases
        self.tescoURL = tescoURL
        self.archived = archived
        self.updatedAt = updatedAt
        self.barcode = barcode
        self.fiberPer100 = fiberPer100
        self.sugarsPer100 = sugarsPer100
        self.saturatedFatPer100 = saturatedFatPer100
        self.saltPer100 = saltPer100
    }

    enum CodingKeys: String, CodingKey {
        case id, brand, category, aliases, archived, barcode
        case nameCZ = "name_cz"
        case measureDomain = "measure_domain"
        case packageSize = "package_size"
        case avgUnitWeightG = "avg_unit_weight_g"
        case priceCZK = "price_czk"
        case caloriesPer100 = "calories_per_100"
        case proteinPer100 = "protein_per_100"
        case fatPer100 = "fat_per_100"
        case carbsPer100 = "carbs_per_100"
        case tescoURL = "tesco_url"
        case updatedAt = "updated_at"
        case fiberPer100 = "fiber_per_100"
        case sugarsPer100 = "sugars_per_100"
        case saturatedFatPer100 = "saturated_fat_per_100"
        case saltPer100 = "salt_per_100"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int64.self, forKey: .id)
        nameCZ = try c.decode(String.self, forKey: .nameCZ)
        brand = try c.decodeIfPresent(String.self, forKey: .brand)
        measureDomain = try c.decodeIfPresent(MeasureDomain.self, forKey: .measureDomain) ?? .weight
        packageSize = try c.decode(Double.self, forKey: .packageSize)
        avgUnitWeightG = try c.decodeIfPresent(Double.self, forKey: .avgUnitWeightG)
        priceCZK = try c.decodeIfPresent(Double.self, forKey: .priceCZK)
        caloriesPer100 = try c.decodeIfPresent(Double.self, forKey: .caloriesPer100)
        proteinPer100 = try c.decodeIfPresent(Double.self, forKey: .proteinPer100)
        fatPer100 = try c.decodeIfPresent(Double.self, forKey: .fatPer100)
        carbsPer100 = try c.decodeIfPresent(Double.self, forKey: .carbsPer100)
        category = try c.decodeIfPresent(String.self, forKey: .category)
        aliases = try c.decodeIfPresent(String.self, forKey: .aliases)
        tescoURL = try c.decodeIfPresent(String.self, forKey: .tescoURL)
        archived = try c.decodeIfPresent(Bool.self, forKey: .archived) ?? false
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
        barcode = try c.decodeIfPresent(String.self, forKey: .barcode)
        fiberPer100 = try c.decodeIfPresent(Double.self, forKey: .fiberPer100)
        sugarsPer100 = try c.decodeIfPresent(Double.self, forKey: .sugarsPer100)
        saturatedFatPer100 = try c.decodeIfPresent(Double.self, forKey: .saturatedFatPer100)
        saltPer100 = try c.decodeIfPresent(Double.self, forKey: .saltPer100)
    }

    /// "Name (brand)" as shown in lists and the shopping list.
    public var displayName: String {
        if let brand, !brand.isEmpty { return "\(nameCZ) (\(brand))" }
        return nameCZ
    }

    /// All four nutrients known.
    public var hasNutrition: Bool {
        caloriesPer100 != nil && proteinPer100 != nil && fatPer100 != nil && carbsPer100 != nil
    }

    /// Grams equivalent of a quantity in the product's base unit, nil when it cannot be
    /// converted (a `count` product without `avgUnitWeightG`, BOT_SPEC §7.8).
    public func grams(for quantity: Double) -> Double? {
        switch measureDomain {
        case .weight: quantity
        case .count: avgUnitWeightG.map { $0 * quantity }
        }
    }

    /// Words to search and match the product by: Czech name, brand and aliases.
    public var searchText: String {
        [nameCZ, brand ?? "", aliases ?? "", category ?? ""].joined(separator: " ")
    }
}

/// A recipe ingredient. `productID` is nil when no catalog product matches; the raw name is
/// always kept (BOT_SPEC §3.3).
public struct RecipeIngredient: Identifiable, Hashable, Codable, Sendable {
    public var id: Int64
    public var recipeID: Int64
    public var productID: Int64?
    public var nameRaw: String
    /// In the base unit of the linked product (g / pcs); approximate when unlinked.
    public var quantity: Double
    /// Original unit from the recipe text ("склянка", "щіпка"); display only.
    public var unitNote: String?
    public var position: Int

    public init(id: Int64 = 0, recipeID: Int64 = 0, productID: Int64? = nil, nameRaw: String,
                quantity: Double, unitNote: String? = nil, position: Int = 0) {
        self.id = id
        self.recipeID = recipeID
        self.productID = productID
        self.nameRaw = nameRaw
        self.quantity = quantity
        self.unitNote = unitNote
        self.position = position
    }

    enum CodingKeys: String, CodingKey {
        case id, quantity, position
        case recipeID = "recipe_id"
        case productID = "product_id"
        case nameRaw = "ingredient_name_raw"
        case unitNote = "unit_note"
    }
}

public struct Recipe: Identifiable, Hashable, Codable, Sendable {
    public var id: Int64
    public var title: String
    public var instructions: String
    /// Comma-separated tags for filters ("сніданок, швидко"). App addition.
    public var tags: String
    public var archived: Bool
    public var createdAt: Date
    public var ingredients: [RecipeIngredient]
    /// Portions one cooking gives; the food diary logs a share of the recipe. App addition.
    public var servings: Double

    public init(id: Int64 = 0, title: String, instructions: String = "", tags: String = "",
                archived: Bool = false, createdAt: Date = Date(), ingredients: [RecipeIngredient] = [], servings: Double = 1) {
        self.id = id
        self.title = title
        self.instructions = instructions
        self.tags = tags
        self.archived = archived
        self.createdAt = createdAt
        self.ingredients = ingredients
        self.servings = servings
    }

    enum CodingKeys: String, CodingKey {
        case id, title, instructions, tags, archived, ingredients, servings
        case createdAt = "created_at"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int64.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        instructions = try c.decodeIfPresent(String.self, forKey: .instructions) ?? ""
        tags = try c.decodeIfPresent(String.self, forKey: .tags) ?? ""
        archived = try c.decodeIfPresent(Bool.self, forKey: .archived) ?? false
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        ingredients = try c.decodeIfPresent([RecipeIngredient].self, forKey: .ingredients) ?? []
        servings = max(try c.decodeIfPresent(Double.self, forKey: .servings) ?? 1, 0.25)
    }

    public var tagList: [String] { Recipe.splitTags(tags) }

    public static func splitTags(_ text: String) -> [String] {
        text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// Ingredients without a catalog product.
    public var unmatchedCount: Int { ingredients.filter { $0.productID == nil }.count }

    /// No ingredient is linked: the recipe adds nothing to a shopping list (BOT_SPEC §7.10).
    public var hasNoLinkedIngredients: Bool { ingredients.allSatisfy { $0.productID == nil } }
}

/// A dish in an order or in the plan draft: recipe and how many times it is cooked this week.
public struct PlannedDish: Hashable, Codable, Sendable {
    public var recipeID: Int64
    public var times: Int

    public init(recipeID: Int64, times: Int) {
        self.recipeID = recipeID
        self.times = times
    }

    enum CodingKeys: String, CodingKey {
        case recipeID = "recipe_id"
        case times = "times_per_week"
    }
}

/// One consolidated shopping list line, a snapshot taken when the order is confirmed.
public struct ShoppingItem: Identifiable, Hashable, Codable, Sendable {
    public var id: Int64
    public var productID: Int64
    public var quantityNeeded: Double
    public var packageCount: Int
    public var quantityToBuy: Double
    public var unitPriceSnapshot: Double?
    public var lineTotalSnapshot: Double?
    /// Ticked in the shopping list. App addition.
    public var checked: Bool

    public init(id: Int64 = 0, productID: Int64, quantityNeeded: Double, packageCount: Int, quantityToBuy: Double,
                unitPriceSnapshot: Double?, lineTotalSnapshot: Double?, checked: Bool = false) {
        self.id = id
        self.productID = productID
        self.quantityNeeded = quantityNeeded
        self.packageCount = packageCount
        self.quantityToBuy = quantityToBuy
        self.unitPriceSnapshot = unitPriceSnapshot
        self.lineTotalSnapshot = lineTotalSnapshot
        self.checked = checked
    }

    enum CodingKeys: String, CodingKey {
        case id, checked
        case productID = "product_id"
        case quantityNeeded = "quantity_needed"
        case packageCount = "package_count"
        case quantityToBuy = "quantity_to_buy"
        case unitPriceSnapshot = "unit_price_snapshot"
        case lineTotalSnapshot = "line_total_snapshot"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int64.self, forKey: .id)
        productID = try c.decode(Int64.self, forKey: .productID)
        quantityNeeded = try c.decode(Double.self, forKey: .quantityNeeded)
        packageCount = try c.decode(Int.self, forKey: .packageCount)
        quantityToBuy = try c.decode(Double.self, forKey: .quantityToBuy)
        unitPriceSnapshot = try c.decodeIfPresent(Double.self, forKey: .unitPriceSnapshot)
        lineTotalSnapshot = try c.decodeIfPresent(Double.self, forKey: .lineTotalSnapshot)
        checked = try c.decodeIfPresent(Bool.self, forKey: .checked) ?? false
    }
}

/// A confirmed weekly order: dishes and the shopping list snapshot (BOT_SPEC §3.4–3.6).
public struct Order: Identifiable, Hashable, Codable, Sendable {
    public var id: Int64
    public var createdAt: Date
    public var dishes: [PlannedDish]
    public var items: [ShoppingItem]

    public init(id: Int64 = 0, createdAt: Date = Date(), dishes: [PlannedDish], items: [ShoppingItem]) {
        self.id = id
        self.createdAt = createdAt
        self.dishes = dishes
        self.items = items
    }

    enum CodingKeys: String, CodingKey {
        case id, dishes, items
        case createdAt = "created_at"
    }

    public var totals: ShoppingTotals { ShoppingTotals(lines: items.map { $0.lineTotalSnapshot }) }
    public var checkedCount: Int { items.filter(\.checked).count }
    public var isShoppingDone: Bool { !items.isEmpty && checkedCount == items.count }
}

/// A saved diet rating (cached so that viewing it again costs nothing). App addition.
public struct Analysis: Identifiable, Hashable, Codable, Sendable {
    public enum Source: String, Codable, Sendable {
        /// Answer of the Claude API.
        case claude
        /// Answer pasted by the user (e.g. from the Claude app on a subscription).
        case manual
    }

    public var id: Int64
    public var createdAt: Date
    public var orderIDs: [Int64]
    /// The aggregated data sent with the rating prompt.
    public var inputText: String
    public var resultText: String
    public var source: Source
    public var model: String?

    public init(id: Int64 = 0, createdAt: Date = Date(), orderIDs: [Int64], inputText: String,
                resultText: String, source: Source, model: String? = nil) {
        self.id = id
        self.createdAt = createdAt
        self.orderIDs = orderIDs
        self.inputText = inputText
        self.resultText = resultText
        self.source = source
        self.model = model
    }

    enum CodingKeys: String, CodingKey {
        case id, source, model
        case createdAt = "created_at"
        case orderIDs = "order_ids"
        case inputText = "input_text"
        case resultText = "result_text"
    }

    /// First line of the rating ("Раціон за 2 замовлення…"), for lists.
    public var headline: String {
        resultText.split(separator: "\n").first.map(String.init) ?? ""
    }

    /// Verdict line with its emoji, if the answer follows the template.
    public var verdict: String? {
        let lines = resultText.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        return lines.last { line in ["🟢", "🟡", "🟠", "🔴"].contains { line.hasPrefix($0) } }
    }
}

/// Everything the app stores: the unit of loading, backups and import.
public struct Library: Codable, Hashable, Sendable {
    public var products: [Product]
    public var recipes: [Recipe]
    public var orders: [Order]
    public var analyses: [Analysis]

    public init(products: [Product] = [], recipes: [Recipe] = [], orders: [Order] = [], analyses: [Analysis] = []) {
        self.products = products
        self.recipes = recipes
        self.orders = orders
        self.analyses = analyses
    }

    public var isEmpty: Bool { products.isEmpty && recipes.isEmpty && orders.isEmpty }

    public func product(_ id: Int64?) -> Product? {
        guard let id else { return nil }
        return products.first { $0.id == id }
    }

    public func recipe(_ id: Int64) -> Recipe? { recipes.first { $0.id == id } }

    public var productsByID: [Int64: Product] {
        Dictionary(products.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    public var recipesByID: [Int64: Recipe] {
        Dictionary(recipes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }
}
