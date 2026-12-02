import Foundation

/// What the food diary counts. Raw values are the keys in the food base, in AI answers and in
/// the database (`diary_items.per100`).
public enum Nutrient: String, CaseIterable, Codable, Sendable {
    case kcal, protein, fat
    case saturatedFat = "saturated_fat"
    case transFat = "trans_fat"
    case carbs, sugars
    /// Free sugars in the WHO sense: added sugars plus sugars of honey, syrups and juices.
    case addedSugars = "added_sugars"
    case fiber, salt, potassium, calcium, iron
    case vitaminD = "vitamin_d"
    case caffeine, alcohol
    /// Millilitres of fluid; only drinks carry it (water in food is not counted).
    case fluid

    public enum Unit: Sendable { case kcal, g, mg, ug, ml }

    public var unit: Unit {
        switch self {
        case .kcal: .kcal
        case .potassium, .calcium, .iron, .caffeine: .mg
        case .vitaminD: .ug
        case .fluid: .ml
        default: .g
        }
    }

    /// Nutrients the AI estimates; minerals and vitamin D come only from the food base and labels.
    public static let estimated: [Nutrient] = [.kcal, .protein, .fat, .saturatedFat, .carbs, .sugars, .addedSugars,
                                               .fiber, .salt, .caffeine, .alcohol, .fluid]
}

/// Amounts of nutrients; a missing key means "unknown", not zero.
public struct Nutrients: Hashable, Sendable, Codable {
    public private(set) var values: [Nutrient: Double]

    public init(_ values: [Nutrient: Double] = [:]) {
        self.values = values.filter { $0.value.isFinite }
    }

    public subscript(_ nutrient: Nutrient) -> Double? {
        get { values[nutrient] }
        set {
            if let newValue, newValue.isFinite { values[nutrient] = max(0, newValue) } else { values[nutrient] = nil }
        }
    }

    public var isEmpty: Bool { values.isEmpty }

    /// Per 100 g → for `grams`.
    public func scaled(_ factor: Double) -> Nutrients {
        Nutrients(values.mapValues { $0 * factor })
    }

    /// Known values added; a nutrient unknown on both sides stays unknown.
    public static func + (lhs: Nutrients, rhs: Nutrients) -> Nutrients {
        var result = lhs.values
        for (key, value) in rhs.values { result[key, default: 0] += value }
        return Nutrients(result)
    }

    // Stored and exchanged as {"kcal": 52, "protein": 0.3, …}.
    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode([String: Double].self)
        var values: [Nutrient: Double] = [:]
        for (key, value) in raw {
            if let nutrient = Nutrient(rawValue: key) { values[nutrient] = value }
        }
        self.init(values)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(Dictionary(uniqueKeysWithValues: values.map { ($0.key.rawValue, $0.value) }))
    }

    public var jsonString: String {
        let data = (try? JSONEncoder.sorted.encode(self)) ?? Data("{}".utf8)
        return String(decoding: data, as: UTF8.self)
    }

    public init(jsonString: String) {
        self = (try? JSONDecoder().decode(Nutrients.self, from: Data(jsonString.utf8))) ?? Nutrients()
    }
}

extension JSONEncoder {
    static var sorted: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }
}
