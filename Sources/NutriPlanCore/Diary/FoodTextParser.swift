import Foundation

/// Free text → diary items on the device, without AI: "дві скибки хліба, сир 30 г, огірок,
/// чай із цукром". Each part is matched to the food base; unknown parts stay as items without
/// nutrients for the user to complete.
public enum FoodTextParser {
    private static let separators = [",", ";", "\n", " і ", " й ", " та ", " и ", " and ", " + "]

    private static let numberWords: [String: Double] = [
        "один": 1, "одна": 1, "одне": 1, "одну": 1, "одно": 1, "one": 1, "a": 1, "an": 1,
        "два": 2, "дві": 2, "две": 2, "two": 2,
        "три": 3, "three": 3, "чотири": 4, "четыре": 4, "four": 4, "п'ять": 5, "пʼять": 5, "пять": 5, "five": 5,
        "пів": 0.5, "половина": 0.5, "половинку": 0.5, "пол": 0.5, "half": 0.5,
    ]

    enum Unit {
        case grams(Double)   // factor to grams/ml
        case portion         // the food's usual portion (slice, piece, serving)
        case volume(Double)  // a fixed volume in ml (glass, cup, spoon)
    }

    /// Unit word prefixes (lowercased, diacritics folded) and what they mean.
    private static let units: [(String, Unit)] = [
        ("кг", .grams(1000)), ("kg", .grams(1000)), ("г", .grams(1)), ("гр", .grams(1)), ("грам", .grams(1)), ("g", .grams(1)),
        ("мл", .grams(1)), ("ml", .grams(1)), ("л", .grams(1000)), ("l", .grams(1000)),
        ("скибк", .portion), ("скибок", .portion), ("ломт", .portion), ("кус", .portion), ("slice", .portion),
        ("шт", .portion), ("pcs", .portion), ("piece", .portion), ("порці", .portion), ("порц", .portion), ("serving", .portion),
        ("склянк", .volume(250)), ("стакан", .volume(250)), ("glass", .volume(250)),
        ("чашк", .volume(250)), ("кружк", .volume(300)), ("cup", .volume(250)), ("mug", .volume(300)),
        ("пляшк", .volume(500)), ("бутылк", .volume(500)), ("bottle", .volume(500)),
        ("ст.л", .volume(15)), ("ложк", .volume(15)), ("tbsp", .volume(15)), ("ч.л", .volume(5)), ("tsp", .volume(5)),
    ]

    /// Words that start a sentence about a meal ("я з'їв на сніданок …") and are not food.
    private static let leadingFillers: Set<String> = [
        "я", "i", "ми", "we", "з'їв", "з'їла", "з'їли", "з'їсти", "їв", "їла", "їли", "випив", "випила", "випили",
        "съел", "съела", "съели", "ел", "ела", "выпил", "выпила", "ate", "had", "drank", "eaten",
        "на", "for", "сніданок", "обід", "вечерю", "перекус", "завтрак", "обед", "ужин", "breakfast", "lunch", "dinner",
        "ще", "ещё", "еще", "also", "потім", "потом", "then",
    ]

    /// A part the food base does not know (often a brand): words to look up online and how much.
    public struct UnknownPart: Sendable, Equatable {
        /// Index of the item in `parseDetailed(_:).items`.
        public var index: Int
        public var query: String
        public var count: Double
        /// A weight or volume was given ("200 г"), so it wins over the product's serving.
        public var hasAmount: Bool
    }

    public static func parse(_ text: String, source: Accuracy = .text) -> [DiaryItem] {
        parseDetailed(text, source: source).items
    }

    /// Items in the order written, and which of them the food base did not know.
    public static func parseDetailed(_ text: String, source: Accuracy = .text) -> (items: [DiaryItem], unknown: [UnknownPart]) {
        // "1,5 кг" is a number, not two parts.
        var parts = [text.replacingOccurrences(of: #"(\d),(\d)"#, with: "$1.$2", options: .regularExpression)]
        for separator in separators {
            parts = parts.flatMap { $0.components(separatedBy: separator) }
        }
        var items: [DiaryItem] = []
        var unknown: [UnknownPart] = []
        for raw in parts {
            guard let parsed = parsePart(raw, source: source) else { continue }
            let (item, missing) = parsed
            if var missing {
                missing.index = items.count
                unknown.append(missing)
            }
            items.append(item)
        }
        return (items, unknown)
    }

    static func parsePart(_ raw: String, source: Accuracy) -> (DiaryItem, UnknownPart?)? {
        let normalized = raw.replacingOccurrences(of: "[’ʼ`]", with: "'", options: .regularExpression)
        var part = normalized.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        // Drop "я з'їв на сніданок" in front of the food, keeping the user's own casing after it.
        while let first = part.split(whereSeparator: \.isWhitespace).first,
              leadingFillers.contains(first.lowercased().trimmingCharacters(in: .punctuationCharacters.subtracting(CharacterSet(charactersIn: "'")))) {
            part = String(part.dropFirst(first.count)).trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        }
        guard !part.isEmpty else { return nil }
        // Split "30г" into "30 г" so numbers and units are separate words.
        let spaced = part.replacingOccurrences(of: #"(\d)([^\d\s.,])"#, with: "$1 $2", options: .regularExpression)
        var words = spaced.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        var number: Double?
        var unit: Unit?
        var nameWords: [String] = []
        var index = 0
        while index < words.count {
            let word = words[index]
            if number == nil, let value = Double(word.replacingOccurrences(of: ",", with: ".")) {
                number = value
            } else if number == nil, let value = numberWords[word] {
                number = value
            } else if unit == nil, let found = unitFor(word) {
                unit = found
            } else {
                nameWords.append(word)
            }
            index += 1
        }
        words = nameWords
        let name = words.joined(separator: " ")
        guard !name.isEmpty else { return nil }
        let count = number ?? 1
        if let food = FoodBase.bestMatch(name) {
            let grams: Double
            switch unit {
            case .grams(let factor)?: grams = count * factor
            case .volume(let ml)?: grams = count * ml
            case .portion?, nil: grams = count * food.portionGrams
            }
            var item = food.item(grams: grams, source: source)
            item.name = displayName(part, fallback: food.name)
            return (item, nil)
        }
        let grams: Double
        switch unit {
        case .grams(let factor)?: grams = count * factor
        case .volume(let ml)?: grams = count * ml
        case .portion?, nil: grams = 100 * count
        }
        let hasAmount: Bool
        switch unit {
        case .grams?, .volume?: hasAmount = true
        case .portion?, nil: hasAmount = false
        }
        return (DiaryItem(name: displayName(part, fallback: name), grams: grams, source: .manual),
                UnknownPart(index: 0, query: name, count: count, hasAmount: hasAmount))
    }

    /// An unknown part completed with a product found online (Open Food Facts): the product's
    /// nutrients, the user's amount when given, else the product's serving (a whole package over
    /// 250 g is not a serving, so 100 g) times the count.
    public static func resolve(_ item: DiaryItem, part: UnknownPart, with product: DiaryItem) -> DiaryItem {
        var resolved = product
        resolved.id = item.id
        resolved.name = "\(item.name) — \(product.name)"
        resolved.grams = part.hasAmount ? item.grams : part.count * (product.grams <= 250 ? product.grams : 100)
        return resolved
    }

    private static func unitFor(_ word: String) -> Unit? {
        let folded = word.folding(options: [.diacriticInsensitive], locale: nil).trimmingCharacters(in: .punctuationCharacters.subtracting(CharacterSet(charactersIn: ".")))
        for (prefix, unit) in units {
            // Short units must match exactly ("г" is not "гречка").
            if prefix.count <= 3 ? folded == prefix || folded == prefix + "." : folded.hasPrefix(prefix) { return unit }
        }
        return nil
    }

    /// The user's own words, capitalized, as the item name.
    private static func displayName(_ part: String, fallback: String) -> String {
        let trimmed = part.trimmingCharacters(in: .whitespaces)
        guard let first = trimmed.first else { return fallback }
        return first.uppercased() + trimmed.dropFirst()
    }
}
