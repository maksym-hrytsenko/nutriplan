import Foundation

/// A food of the user's own base. It is learned when a description names something the bundled
/// base does not know (found in Open Food Facts or estimated by the AI), typed in, or read from a
/// label photo. The text parser matches these before the bundled base, so the next description
/// knows them, and the user's correction (e.g. their own bread's label) wins over the generic food.
public struct UserFood: Codable, Hashable, Sendable, Identifiable {
    public enum Origin: String, Codable, Sendable, CaseIterable {
        case ai, online, label, manual
    }

    public var id: Int64
    public var name: String
    public var per100: Nutrients
    /// One usual portion in grams (ml for drinks), used when a description gives only a count.
    public var portionGrams: Double
    public var drink: Bool
    public var origin: Origin
    public var updatedAt: Date

    public init(id: Int64 = 0, name: String, per100: Nutrients = Nutrients(), portionGrams: Double = 100, drink: Bool = false,
                origin: Origin = .manual, updatedAt: Date = Date()) {
        self.id = id
        self.name = name
        self.per100 = per100
        self.portionGrams = portionGrams
        self.drink = drink
        self.origin = origin
        self.updatedAt = updatedAt
    }

    public var key: String { "user:\(id)" }

    /// AI values are an estimate; Open Food Facts and labels are label data; typed values are manual.
    public var accuracy: Accuracy {
        switch origin {
        case .ai: .text
        case .online, .label: .label
        case .manual: .manual
        }
    }

    /// The same food in the form the text parser matches.
    public var baseFood: BaseFood {
        BaseFood(key: key, group: BaseFood.userGroup, names: ["uk": name, "ru": name, "en": name, "cs": name],
                 portionGrams: portionGrams, drink: drink, per100: per100, accuracy: accuracy)
    }

    public func item(grams: Double? = nil) -> DiaryItem {
        DiaryItem(name: name, grams: grams ?? portionGrams, per100: per100, drink: drink, source: accuracy, foodKey: key)
    }

    /// Name as stored for matching: the food words of a description part ("хлопці snickers").
    public static func normalizedName(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

extension DiaryItem {
    /// Several items as one (an AI answer with components for one described food): the total
    /// weight and the weighted nutrients per 100 g.
    public static func combined(_ items: [DiaryItem], name: String) -> DiaryItem? {
        let total = items.reduce(0) { $0 + max(0, $1.grams) }
        guard total > 0 else { return nil }
        var per100 = Nutrients()
        for nutrient in Nutrient.allCases {
            let known = items.filter { $0.per100[nutrient] != nil }
            guard !known.isEmpty else { continue }
            per100[nutrient] = known.reduce(0) { $0 + ($1.per100[nutrient] ?? 0) * max(0, $1.grams) } / total
        }
        let drink = items.allSatisfy(\.drink)
        return DiaryItem(name: name, grams: total, per100: per100, drink: drink,
                         source: items.map(\.source).max { $0.rank < $1.rank } ?? .text)
    }
}

/// Values per 100 g from the text of a nutrition label (Vision OCR on the device): Czech,
/// Ukrainian, Russian, English and German keywords. The first number after a keyword is taken,
/// which on two-column labels is the "per 100 g" column; the user checks the result.
public enum NutritionLabel {
    private static let keywords: [(Nutrient, [String])] = [
        (.saturatedFat, ["nasycené", "nasycene", "насичені", "насичених", "насыщенные", "saturates", "saturated", "gesättigte", "gesattigte"]),
        (.sugars, ["cukry", "cukru", "цукри", "цукрів", "сахара", "сахаров", "sugars", "sugar", "zucker"]),
        (.fiber, ["vláknina", "vlaknina", "клітковина", "клетчатка", "пищевые волокна", "fibre", "fiber", "ballaststoffe"]),
        (.protein, ["bílkoviny", "bilkoviny", "білки", "білок", "белки", "белок", "protein", "eiweiß", "eiweiss"]),
        (.salt, ["sůl", "sul", "сіль", "соль", "salt", "salz"]),
        (.carbs, ["sacharidy", "вуглеводи", "вуглеводів", "углеводы", "carbohydrate", "carbohydrates", "kohlenhydrate"]),
        (.fat, ["tuky", "tuk", "жири", "жирів", "жиры", "fat", "fett"]),
    ]

    public static func parse(lines: [String]) -> Nutrients {
        let text = lines.joined(separator: " ").lowercased()
            .replacingOccurrences(of: #"(\d),(\d)"#, with: "$1.$2", options: .regularExpression)
        var result = Nutrients()
        if let kcal = number(before: "kcal", in: text) ?? number(before: "ккал", in: text) {
            result[.kcal] = kcal
        } else if let kj = number(before: "kj", in: text) ?? number(before: "кдж", in: text) {
            result[.kcal] = (kj / 4.184).rounded()
        }
        var taken: [Range<String.Index>] = []
        for (nutrient, words) in keywords {
            for word in words {
                guard let range = firstWord(word, in: text, excluding: taken),
                      let (value, end) = number(after: range.upperBound, in: text) else { continue }
                result[nutrient] = value
                // The keyword up to its number is used ("saturated fat 3" is not "fat 3").
                taken.append(range.lowerBound..<end)
                break
            }
        }
        return result
    }

    /// A keyword as a whole word that is not part of an already used keyword ("cukry" in "z toho cukry").
    private static func firstWord(_ word: String, in text: String, excluding taken: [Range<String.Index>]) -> Range<String.Index>? {
        var start = text.startIndex
        while let range = text.range(of: word, range: start..<text.endIndex) {
            let before = range.lowerBound == text.startIndex ? nil : text[text.index(before: range.lowerBound)]
            let after = range.upperBound == text.endIndex ? nil : text[range.upperBound]
            let whole = !(before?.isLetter ?? false) && !(after?.isLetter ?? false)
            if whole, !taken.contains(where: { $0.overlaps(range) }) { return range }
            start = range.upperBound
        }
        return nil
    }

    /// The first number within 40 characters after a keyword ("tuky 3.2 g", "Fat: <0.5g").
    private static func number(after index: String.Index, in text: String) -> (Double, String.Index)? {
        let end = text.index(index, offsetBy: 40, limitedBy: text.endIndex) ?? text.endIndex
        guard let match = text.range(of: #"\d+(\.\d+)?"#, options: .regularExpression, range: index..<end),
              let value = Double(text[match]) else { return nil }
        return (value, match.upperBound)
    }

    /// The number right before a unit ("1046 kj / 250 kcal" → 250 for kcal).
    private static func number(before unit: String, in text: String) -> Double? {
        guard let match = text.range(of: #"(\d+(\.\d+)?)\s*"# + NSRegularExpression.escapedPattern(for: unit), options: .regularExpression),
              let digits = text[match].range(of: #"\d+(\.\d+)?"#, options: .regularExpression) else { return nil }
        return Double(text[match][digits])
    }
}
