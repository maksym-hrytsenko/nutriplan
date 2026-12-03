import Foundation

/// A generic food of the bundled base (`Resources/Foods/foods.json`, built by `tools/foods.py`
/// from USDA FoodData Central, public domain).
public struct BaseFood: Hashable, Sendable, Identifiable, Decodable {
    public var key: String
    public var fdcID: Int
    public var group: String
    /// Names by language code: uk, ru, en, cs.
    public var names: [String: String]
    /// A usual portion in grams (or ml for drinks).
    public var portionGrams: Double
    /// Portion kind: slice, piece, serving, tbsp, tsp, glass, cup, bottle.
    public var portion: String
    /// NOVA group 1–4 (1 unprocessed … 4 ultra-processed).
    public var nova: Int
    public var fruitVeg: Bool
    public var drink: Bool
    public var per100: Nutrients
    /// Accuracy of items of this food; nil for the bundled base (`.database`, or what the caller passes).
    public var accuracy: Accuracy?

    public static let userGroup = "user"

    public var id: String { key }

    public init(key: String, fdcID: Int = 0, group: String, names: [String: String], portionGrams: Double, portion: String = "serving",
                nova: Int = 0, fruitVeg: Bool = false, drink: Bool, per100: Nutrients, accuracy: Accuracy? = nil) {
        self.key = key
        self.fdcID = fdcID
        self.group = group
        self.names = names
        self.portionGrams = portionGrams
        self.portion = portion
        self.nova = nova
        self.fruitVeg = fruitVeg
        self.drink = drink
        self.per100 = per100
        self.accuracy = accuracy
    }

    enum CodingKeys: String, CodingKey {
        case key, group, names, portion, nova, drink, per100
        case fdcID = "fdc_id"
        case portionGrams = "portion_g"
        case fruitVeg = "fruit_veg"
    }

    /// Name in the interface language, falling back to Ukrainian and English.
    public var name: String {
        names[Localization.effectiveCode] ?? names["uk"] ?? names["en"] ?? key
    }

    /// A diary item of this food.
    public func item(grams: Double? = nil, source: Accuracy = .database) -> DiaryItem {
        DiaryItem(name: name, grams: grams ?? portionGrams, per100: per100, nova: nova > 0 ? nova : nil, fruitVeg: fruitVeg,
                  drink: drink, source: accuracy ?? source, foodKey: key)
    }
}

/// The bundled generic foods: lookup by key and search by name in every language.
public enum FoodBase {
    private struct File: Decodable {
        var source: String
        var foods: [BaseFood]
    }

    private static let file: File = {
        guard let url = Bundle.module.url(forResource: "foods", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let file = try? JSONDecoder().decode(File.self, from: data) else {
            return File(source: "", foods: [])
        }
        return file
    }()

    public static var foods: [BaseFood] { file.foods }
    public static var source: String { file.source }

    private static let index: [String: BaseFood] = Dictionary(file.foods.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })

    public static func food(_ key: String?) -> BaseFood? {
        guard let key else { return nil }
        return index[key]
    }

    public static var drinks: [BaseFood] { foods.filter(\.drink) }

    /// Foods whose names in any language match the query words (word forms, diacritics ignored).
    public static func search(_ query: String, limit: Int = 30) -> [BaseFood] {
        let words = Self.words(query)
        guard !words.isEmpty else { return foods.sorted { $0.name < $1.name } }
        let scored = foods.compactMap { food -> (BaseFood, Double)? in
            let score = Self.score(words, food)
            return score > 0 ? (food, score) : nil
        }
        return scored.sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.name < $1.0.name }.prefix(limit).map(\.0)
    }

    /// The single best food for a free-text name ("курячого філе", "jablko"), or nil.
    public static func bestMatch(_ name: String, threshold: Double = 0.5) -> BaseFood? {
        let words = Self.words(name)
        guard !words.isEmpty else { return nil }
        let best = foods.map { ($0, score(words, $0)) }.max { $0.1 < $1.1 }
        guard let best, best.1 >= threshold else { return nil }
        return best.0
    }

    static func score(_ query: [String], _ food: BaseFood) -> Double {
        var best = 0.0
        for name in food.names.values {
            let words = Self.words(name)
            guard !words.isEmpty else { continue }
            let hits = query.filter { q in words.contains { sameWord(q, $0) } }
            // Matching the first word of the name ("хліб" in "Хліб білий") weighs more.
            let leading = words.first.map { first in query.contains { sameWord($0, first) } } ?? false
            let score = Double(hits.count) / Double(max(query.count, words.count)) + (leading ? 0.25 : 0)
            best = max(best, score)
        }
        return best
    }

    /// Lowercased words without diacritics.
    public static func words(_ text: String) -> [String] {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            .components(separatedBy: CharacterSet.letters.inverted)
            .filter { $0.count >= 2 }
    }

    /// Two forms of one word: one is the start of the other ("хліб"/"хліба"), or they share a
    /// beginning of at least 3 letters covering 70 % of the shorter ("яйця"/"яйце",
    /// "молока"/"молоко"), but not "гречка"/"греческий".
    public static func sameWord(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        let shorter = min(a.count, b.count)
        guard shorter >= 2 else { return false }
        if a.hasPrefix(b) || b.hasPrefix(a) { return shorter >= 3 || a.count == b.count }
        let common = zip(a, b).prefix { $0 == $1 }.count
        return common >= 3 && Double(common) >= 0.7 * Double(shorter)
    }
}
