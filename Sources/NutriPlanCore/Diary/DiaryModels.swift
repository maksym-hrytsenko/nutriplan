import Foundation

/// Where a diary record's numbers come from: shown as its "accuracy" badge.
public enum Accuracy: String, Codable, CaseIterable, Sendable {
    /// Product label: barcode (Open Food Facts) or a catalog product with nutrition.
    case label
    /// Generic food base (USDA) with a weight the user chose.
    case database
    /// A portion of the user's recipe, from its linked products.
    case recipe
    /// AI estimate from a photo.
    case photo
    /// AI or on-device estimate from a description.
    case text
    /// Typed by the user.
    case manual

    /// Lower is more trustworthy; an entry shows its least trustworthy item.
    public var rank: Int {
        switch self {
        case .label: 0
        case .database: 1
        case .recipe: 2
        case .manual: 3
        case .text: 4
        case .photo: 5
        }
    }
}

public enum Meal: String, Codable, CaseIterable, Sendable {
    case breakfast, lunch, dinner, snack, drinks

    /// The meal a time of day most likely belongs to.
    public static func suggested(for date: Date, calendar: Calendar = .current) -> Meal {
        let minutes = calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date)
        switch minutes {
        case 4 * 60..<(10 * 60 + 30): return .breakfast
        case (11 * 60 + 30)..<15 * 60: return .lunch
        case 17 * 60..<22 * 60: return .dinner
        default: return .snack
        }
    }
}

/// One food or drink inside a diary record, with nutrients per 100 g (ml).
public struct DiaryItem: Codable, Hashable, Sendable, Identifiable {
    public var id: Int64
    public var name: String
    /// Grams, or millilitres for drinks (1 ml ≈ 1 g).
    public var grams: Double
    public var per100: Nutrients
    /// NOVA processing group 1–4, nil when unknown.
    public var nova: Int?
    /// Counts towards "fruit and vegetables" (WHO: 400 g a day; potatoes and juices excluded).
    public var fruitVeg: Bool
    public var drink: Bool
    public var source: Accuracy
    /// Key in the generic food base.
    public var foodKey: String?
    public var productID: Int64?
    public var barcode: String?

    public init(id: Int64 = 0, name: String, grams: Double, per100: Nutrients = Nutrients(), nova: Int? = nil,
                fruitVeg: Bool = false, drink: Bool = false, source: Accuracy = .manual, foodKey: String? = nil,
                productID: Int64? = nil, barcode: String? = nil) {
        self.id = id
        self.name = name
        self.grams = grams
        self.per100 = per100
        self.nova = nova
        self.fruitVeg = fruitVeg
        self.drink = drink
        self.source = source
        self.foodKey = foodKey
        self.productID = productID
        self.barcode = barcode
    }

    enum CodingKeys: String, CodingKey {
        case id, name, grams, per100, nova, drink, source, barcode
        case fruitVeg = "fruit_veg"
        case foodKey = "food_key"
        case productID = "product_id"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(Int64.self, forKey: .id) ?? 0
        name = try c.decode(String.self, forKey: .name)
        grams = try c.decodeIfPresent(Double.self, forKey: .grams) ?? 0
        per100 = try c.decodeIfPresent(Nutrients.self, forKey: .per100) ?? Nutrients()
        nova = try c.decodeIfPresent(Int.self, forKey: .nova)
        fruitVeg = try c.decodeIfPresent(Bool.self, forKey: .fruitVeg) ?? false
        drink = try c.decodeIfPresent(Bool.self, forKey: .drink) ?? false
        source = try c.decodeIfPresent(Accuracy.self, forKey: .source) ?? .manual
        foodKey = try c.decodeIfPresent(String.self, forKey: .foodKey)
        productID = try c.decodeIfPresent(Int64.self, forKey: .productID)
        barcode = try c.decodeIfPresent(String.self, forKey: .barcode)
    }

    public var nutrients: Nutrients { per100.scaled(grams / 100) }
    public var kcal: Double? { nutrients[.kcal] }
}

/// A diary record: one meal, snack or drink, with the items it consists of.
public struct DiaryEntry: Codable, Hashable, Sendable, Identifiable {
    public var id: Int64
    public var eatenAt: Date
    public var meal: Meal
    public var title: String
    /// The user's comment ("на олії, без цукру"); also sent to the AI with a photo.
    public var note: String?
    public var items: [DiaryItem]
    public var recipeID: Int64?
    /// JPEG file name in the diary photo folder (kept only on the device).
    public var photo: String?
    public var favorite: Bool
    public var createdAt: Date

    public init(id: Int64 = 0, eatenAt: Date = Date(), meal: Meal? = nil, title: String, note: String? = nil,
                items: [DiaryItem] = [], recipeID: Int64? = nil, photo: String? = nil, favorite: Bool = false,
                createdAt: Date = Date()) {
        self.id = id
        self.eatenAt = eatenAt
        self.meal = meal ?? Meal.suggested(for: eatenAt)
        self.title = title
        self.note = note
        self.items = items
        self.recipeID = recipeID
        self.photo = photo
        self.favorite = favorite
        self.createdAt = createdAt
    }

    enum CodingKeys: String, CodingKey {
        case id, meal, title, note, items, photo, favorite
        case eatenAt = "eaten_at"
        case recipeID = "recipe_id"
        case createdAt = "created_at"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(Int64.self, forKey: .id) ?? 0
        eatenAt = try c.decode(Date.self, forKey: .eatenAt)
        meal = try c.decodeIfPresent(Meal.self, forKey: .meal) ?? Meal.suggested(for: eatenAt)
        title = try c.decode(String.self, forKey: .title)
        note = try c.decodeIfPresent(String.self, forKey: .note)
        items = try c.decodeIfPresent([DiaryItem].self, forKey: .items) ?? []
        recipeID = try c.decodeIfPresent(Int64.self, forKey: .recipeID)
        photo = try c.decodeIfPresent(String.self, forKey: .photo)
        favorite = try c.decodeIfPresent(Bool.self, forKey: .favorite) ?? false
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? eatenAt
    }

    public var nutrients: Nutrients { items.reduce(Nutrients()) { $0 + $1.nutrients } }
    public var kcal: Double { nutrients[.kcal] ?? 0 }
    public var fluid: Double { nutrients[.fluid] ?? 0 }
    public var isDrink: Bool { !items.isEmpty && items.allSatisfy(\.drink) }

    /// The least trustworthy source among the items.
    public var accuracy: Accuracy {
        items.map(\.source).max { $0.rank < $1.rank } ?? .manual
    }

    /// A copy to log again (recent, favourite, "same as yesterday"); `meal` nil keeps the original.
    public func repeated(at date: Date, meal: Meal? = nil) -> DiaryEntry {
        var copy = self
        copy.id = 0
        copy.eatenAt = date
        if let meal { copy.meal = meal }
        copy.createdAt = Date()
        copy.favorite = false
        copy.items = items.map { var item = $0; item.id = 0; return item }
        return copy
    }
}
