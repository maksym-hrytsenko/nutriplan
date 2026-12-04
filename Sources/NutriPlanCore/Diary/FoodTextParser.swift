import Foundation

/// Free text → diary items on the device, without AI: "дві скибки хліба, сир 30 г, огірок,
/// чай із цукром", also dictated text without commas ("2 бутерброди з ковбасою і сиром 1 круасан
/// пів літра кави з молоком"). Each part is matched to the food base and "X з Y" becomes X plus Y.
/// The user's own foods (`UserFood`) are matched first. Parts nothing knows are returned as
/// lookups: brands (Latin words) for Open Food Facts, the rest for the AI; `approximate` gives
/// whatever stays unknown an average, so every item has nutrients.
public enum FoodTextParser {
    private static let separators = [",", ";", "\n", " і ", " й ", " та ", " и ", " and ", " + ", " а також ", " а еще "]

    private static let numberWords: [String: Double] = [
        "один": 1, "одна": 1, "одне": 1, "одну": 1, "одно": 1, "one": 1, "a": 1, "an": 1,
        "два": 2, "дві": 2, "две": 2, "two": 2, "пару": 2, "пара": 2, "кілька": 2, "несколько": 2,
        "три": 3, "three": 3, "чотири": 4, "четыре": 4, "four": 4, "п'ять": 5, "пять": 5, "five": 5,
        "пів": 0.5, "половина": 0.5, "половинку": 0.5, "пол": 0.5, "half": 0.5, "півтора": 1.5, "полтора": 1.5,
        "трохи": 0.5, "трішки": 0.5, "небагато": 0.5, "немного": 0.5, "чуть": 0.5,
    ]
    /// Number words that never start a new part in dictated text ("a cup", "one" inside a phrase).
    private static let quietNumbers: Set<String> = ["a", "an", "one"]

    enum Unit {
        case grams(Double)   // factor to grams/ml
        case portion         // the food's usual portion (slice, piece, serving)
        case volume(Double)  // a fixed volume in ml (glass, cup, spoon)
    }

    /// Unit word prefixes (lowercased, diacritics folded) and what they mean.
    private static let units: [(String, Unit)] = [
        ("кг", .grams(1000)), ("kg", .grams(1000)), ("г", .grams(1)), ("гр", .grams(1)), ("грам", .grams(1)), ("g", .grams(1)),
        ("мл", .grams(1)), ("ml", .grams(1)), ("мілілітр", .grams(1)), ("миллилитр", .grams(1)),
        ("л", .grams(1000)), ("l", .grams(1000)), ("літр", .grams(1000)), ("литр", .grams(1000)), ("liter", .grams(1000)), ("litre", .grams(1000)),
        ("скибк", .portion), ("скибок", .portion), ("ломт", .portion), ("кус", .portion), ("slice", .portion),
        ("шт", .portion), ("pcs", .portion), ("piece", .portion), ("порці", .portion), ("порц", .portion), ("serving", .portion),
        ("склянк", .volume(250)), ("стакан", .volume(250)), ("glass", .volume(250)),
        ("чашк", .volume(250)), ("кружк", .volume(300)), ("cup", .volume(250)), ("mug", .volume(300)),
        ("пляшк", .volume(500)), ("бутылк", .volume(500)), ("bottle", .volume(500)),
        ("стл", .volume(15)), ("ложк", .volume(15)), ("tbsp", .volume(15)), ("чл", .volume(5)), ("tsp", .volume(5)),
    ]
    private static let liquidUnits: Set<String> = ["мл", "ml", "л", "l"]
    private static let liquidUnitPrefixes = ["літр", "литр", "liter", "litre", "мілілітр", "миллилитр"]

    /// Words that start a sentence about a meal ("я з'їв на сніданок …") or carry no food.
    private static let fillers: Set<String> = [
        "я", "i", "ми", "we", "з'їв", "з'їла", "з'їли", "з'їсти", "їв", "їла", "їли", "випив", "випила", "випили",
        "съел", "съела", "съели", "ел", "ела", "выпил", "выпила", "ate", "had", "drank", "eaten",
        "сніданок", "обід", "вечерю", "перекус", "завтрак", "обед", "ужин", "breakfast", "lunch", "dinner",
        "ще", "ещё", "еще", "also", "потім", "потом", "then", "також", "тоже", "приблизно", "примерно", "about", "of",
        "десь", "близько", "где-то", "около", "around", "~", "≈",
    ]

    /// "X з Y": X is the dish, Y what comes with it.
    private static let connectors: Set<String> = ["з", "із", "зі", "с", "со", "with", "на", "в", "у", "in"]

    /// "та/і" inside one dish once its fillings are joined back ("з ковбасою та соусом песто").
    private static let joiners: Set<String> = ["та", "і", "й", "и", "and"]

    /// Instrumental case endings (uk/ru): "з сиром", "з ковбасою", "з горіхами" name a filling.
    private static let instrumentalEndings = ["ою", "ею", "єю", "ами", "ями", "ом", "ем", "єм", "ям", "ой", "ей"]

    /// Everyday words the base names do not cover (folded prefixes → base key).
    private static let aliases: [(String, String)] = [
        ("бутерброд", "bread_white"), ("сендвіч", "bread_white"), ("сэндвич", "bread_white"), ("sandwich", "bread_white"),
        ("тост", "bread_white"), ("toast", "bread_white"), ("батон", "bread_white"),
        ("ковбас", "bologna"), ("колбас", "bologna"), ("сардельк", "sausage"),
        ("творог", "cottage_cheese"),
        ("цукр", "sugar"), ("цукор", "sugar"), ("сахар", "sugar"),
        ("песто", "pesto"), ("pesto", "pesto"),
        ("кофе", "coffee"), ("кофі", "coffee"), ("капучино", "coffee"), ("латте", "coffee"),
        ("горіх", "walnuts"), ("орех", "walnuts"), ("кеш", "cashews"), ("cashew", "cashews"),
        ("хлоп", "cornflakes"), ("пластівц", "cornflakes"), ("хлопь", "cornflakes"), ("cereal", "cornflakes"), ("flakes", "cornflakes"),
        ("мюсл", "granola"), ("гранол", "granola"),
        ("протеїн", "protein_powder"), ("протеин", "protein_powder"), ("protein", "protein_powder"),
        ("трубочк", "pastry_cream"), ("еклер", "pastry_cream"), ("эклер", "pastry_cream"), ("тістечк", "pastry_cream"), ("пирожн", "pastry_cream"),
        ("вафл", "wafers"), ("молоц", "milk_low"), ("молоч", "milk_low"), ("млинц", "pancakes"), ("млинч", "pancakes"), ("блин", "pancakes"),
        ("шоколад", "chocolate_milk"), ("каш", "oatmeal_cooked"), ("омлет", "egg_fried"),
        ("картопл", "potato_boiled"), ("пюре", "potato_boiled"), ("макарон", "pasta_cooked"), ("спагет", "pasta_cooked"),
        ("курк", "chicken_breast"), ("курят", "chicken_breast"), ("курин", "chicken_breast"), ("м'яс", "pork_loin"), ("мяс", "pork_loin"),
    ]

    /// Whole words only ("сир" is cheese, "сироп" is not).
    private static let exactAliases: [String: String] = Dictionary(uniqueKeysWithValues:
        ["сир", "сиру", "сиром", "сирі", "сира", "сирок", "сирком", "сыр", "сыра", "сыру", "сыром", "cheese"].map { ($0, "cheese_edam") }
        // "кава" is coffee, not "кавун" (watermelon) by a shared beginning.
        + ["кава", "кави", "каву", "кавою", "каві", "coffee"].map { ($0, "coffee") })

    /// A part to look up: a brand (Open Food Facts, then the AI) or a food nothing knows (the AI).
    public struct UnknownPart: Sendable, Equatable {
        /// Latin words the bases do not know.
        public var brand: Bool
        /// The food words of the part without amounts ("хлопці snickers"): the name it is learned under.
        public var name: String
        /// Index of the first item of this part in `parseDetailed(_:).items`.
        public var index: Int
        /// How many items the part produced (a found product replaces them all).
        public var span: Int
        /// Words to search online: the brand words ("snickers"), or the food words.
        public var query: String
        /// English name of what the base recognized in the part ("Granola"), to narrow the search.
        public var hint: String?
        public var count: Double
        /// A weight or volume was given ("200 г"), so it wins over the product's serving.
        public var hasAmount: Bool
        /// The user's words for the part.
        public var text: String
        public var grams: Double
        public var liquid: Bool
    }

    /// Items with nutrients for every part, without any lookup (unknown parts approximated).
    public static func parse(_ text: String, source: Accuracy = .text, userFoods: [BaseFood] = []) -> [DiaryItem] {
        let parsed = parseDetailed(text, source: source, userFoods: userFoods)
        var items = parsed.items
        for part in parsed.unknown {
            for index in part.index..<(part.index + part.span) { items[index] = approximate(items[index], drink: part.liquid) }
        }
        return items
    }

    /// Items in the order written, and the parts to look up. Items of such a part may lack
    /// nutrients: `approximate` them when the lookup finds nothing.
    public static func parseDetailed(_ text: String, source: Accuracy = .text, userFoods: [BaseFood] = []) -> (items: [DiaryItem], unknown: [UnknownPart]) {
        var items: [DiaryItem] = []
        var unknown: [UnknownPart] = []
        for raw in split(text) {
            guard let parsed = parsePart(raw, source: source, userFoods: userFoods) else { continue }
            if var brand = parsed.brand {
                brand.index = items.count
                brand.span = parsed.items.count
                unknown.append(brand)
            }
            items += parsed.items
        }
        return (items, unknown)
    }

    // MARK: Splitting

    /// Parts by commas and "і/та", sentence ends of dictation, and numbers that start a new food
    /// ("… з сиром 1 круасан пів літра кави"), but not a number after a food ("сир 30 г").
    static func split(_ text: String) -> [String] {
        var normalized = text.replacingOccurrences(of: "[’ʼ`]", with: "'", options: .regularExpression)
        // "ст.л." and "ч.л." keep their dots out of the sentence splitting below.
        normalized = normalized.replacingOccurrences(of: #"(?i)\b(ст|ч)\.\s?л\.?"#, with: "$1л", options: .regularExpression)
        // "1,5 кг" is a number, not two parts; "30г" is "30 г".
        normalized = normalized.replacingOccurrences(of: #"(\d),(\d)"#, with: "$1.$2", options: .regularExpression)
        normalized = normalized.replacingOccurrences(of: #"(?<!\d)[.!?]|[.!?](?!\d)"#, with: ",", options: .regularExpression)
        normalized = normalized.replacingOccurrences(of: #"(\d)([^\d\s.,])"#, with: "$1 $2", options: .regularExpression)
        var parts = [normalized]
        for separator in separators {
            parts = parts.flatMap { $0.components(separatedBy: separator) }
        }
        return joinFillings(parts.flatMap(splitOnNumbers).flatMap(splitAfterFillings))
    }

    /// Dictation runs dishes together: "… з горіхами кеш'ю кава пів літра", "… соусом песто хлоп'я".
    /// After a filling in the instrumental case, a food word in another case that does not
    /// complete the filling's name ("соусом песто" is one food) starts the next dish.
    static func splitAfterFillings(_ part: String) -> [String] {
        let words = part.split(whereSeparator: \.isWhitespace).map(String.init)
        var chunks: [[String]] = [[]]
        var filling: [String] = []
        var inFilling = false
        for word in words {
            let lower = clean(word)
            if connectors.contains(lower) {
                inFilling = true
                filling = []
            } else if !isNumber(lower), unitFor(lower) == nil, !fillers.contains(lower) {
                if chunks[chunks.count - 1].allSatisfy({ fillers.contains(clean($0)) }), isInstrumental(lower) { inFilling = true }
                if inFilling, filling.contains(where: isInstrumental), !isInstrumental(lower), isFoodWord(lower),
                   !isOneFood(filling + [lower]) {
                    chunks.append([])
                    filling = []
                    inFilling = false
                } else if inFilling {
                    filling.append(lower)
                }
            }
            chunks[chunks.count - 1].append(word)
        }
        return chunks.filter { !$0.isEmpty }.map { $0.joined(separator: " ") }
    }

    /// A part that is only a filling ("та соусом песто", "та горіхами кеш'ю") belongs to the dish
    /// before it, if that dish has fillings ("бутерброди з ковбасою").
    static func joinFillings(_ parts: [String]) -> [String] {
        var joined: [String] = []
        for part in parts {
            let words = part.split(whereSeparator: \.isWhitespace).map { clean(String($0)) }.filter { !$0.isEmpty && !fillers.contains($0) }
            if let first = words.first, let previous = joined.last,
               connectors.contains(first) || isInstrumental(first),
               previous.split(whereSeparator: \.isWhitespace).contains(where: { connectors.contains(clean(String($0))) }) {
                let rest = connectors.contains(first) ? String(part.trimmingCharacters(in: .whitespaces).drop { !$0.isWhitespace }) : part
                joined[joined.count - 1] = previous + " та " + rest.trimmingCharacters(in: .whitespaces)
            } else {
                joined.append(part)
            }
        }
        return joined
    }

    static func isInstrumental(_ word: String) -> Bool {
        word.count >= 4 && !isNumber(word) && unitFor(word) == nil && instrumentalEndings.contains(where: word.hasSuffix)
    }

    private static func isFoodWord(_ word: String) -> Bool {
        alias(word) != nil || FoodBase.bestMatch(word, threshold: 0.75) != nil
    }

    private static func isOneFood(_ group: [String]) -> Bool {
        guard let food = FoodBase.bestMatch(group.joined(separator: " "), threshold: 0.75) else { return false }
        return covers(food, group)
    }

    private static func splitOnNumbers(_ part: String) -> [String] {
        let words = part.split(whereSeparator: \.isWhitespace).map(String.init)
        var chunks: [[String]] = [[]]
        var hasName = false
        for (index, word) in words.enumerated() {
            let lower = clean(word)
            let afterUnit = index > 0 && unitFor(clean(words[index - 1])) != nil
            if hasName, isNumber(lower), !quietNumbers.contains(lower), !afterUnit, startsFood(after: index, in: words) {
                while let last = chunks[chunks.count - 1].last, connectors.contains(clean(last)) {
                    chunks[chunks.count - 1].removeLast()
                }
                chunks.append([])
                hasName = false
            }
            chunks[chunks.count - 1].append(word)
            if !isNumber(lower), unitFor(lower) == nil, !fillers.contains(lower), !connectors.contains(lower) { hasName = true }
        }
        return chunks.map { $0.joined(separator: " ") }
    }

    /// After a number: a food word, or a unit and then a food word.
    private static func startsFood(after index: Int, in words: [String]) -> Bool {
        var next = index + 1
        if next < words.count, unitFor(clean(words[next])) != nil { next += 1 }
        guard next < words.count else { return false }
        let word = clean(words[next])
        // "60 з йогуртом" is the amount of what came before, not a new food.
        return !isNumber(word) && unitFor(word) == nil && !connectors.contains(word)
    }

    private static func isNumber(_ word: String) -> Bool {
        Double(word) != nil || numberWords[word] != nil
    }

    private static func clean(_ word: String) -> String {
        word.lowercased().trimmingCharacters(in: .punctuationCharacters.subtracting(CharacterSet(charactersIn: "'.")))
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
    }

    // MARK: One part

    struct Parsed {
        var items: [DiaryItem]
        var brand: UnknownPart?
    }

    static func parsePart(_ raw: String, source: Accuracy, userFoods: [BaseFood] = []) -> Parsed? {
        var part = raw.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        // Drop "я з'їв на сніданок" in front of the food, keeping the user's own casing after it.
        while let first = part.split(whereSeparator: \.isWhitespace).first,
              fillers.contains(clean(String(first))) || connectors.contains(clean(String(first))) {
            part = String(part.dropFirst(first.count)).trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        }
        guard !part.isEmpty else { return nil }
        var number: Double?
        var unit: Unit?
        var liquid = false
        var groups: [[String]] = [[]]
        for word in part.split(whereSeparator: \.isWhitespace).map({ clean(String($0)) }) where !word.isEmpty {
            if number == nil, let value = Double(word) {
                number = value
            } else if number == nil, let value = numberWords[word] {
                number = value
            } else if unit == nil, let found = unitFor(word) {
                unit = found
                if case .volume = found { liquid = true }
                if liquidUnits.contains(word) || liquidUnitPrefixes.contains(where: word.hasPrefix) { liquid = true }
            } else if connectors.contains(word) || joiners.contains(word) {
                if !groups[groups.count - 1].isEmpty { groups.append([]) }
            } else if !fillers.contains(word) {
                groups[groups.count - 1].append(word)
            }
        }
        groups.removeAll { $0.isEmpty }
        guard !groups.isEmpty else { return nil }
        let count = number ?? 1
        let name = displayName(part)
        let explicit: Double?
        var perPortion = true
        switch unit {
        case .grams(let factor)?: explicit = count * factor; perPortion = false
        case .volume(let ml)?: explicit = count * ml; perPortion = false
        case .portion?, nil: explicit = nil
        }

        var foods: [BaseFood] = []
        var leftovers: [String] = []
        for group in groups {
            let matched = match(group, userFoods: userFoods)
            for food in matched.foods where !foods.contains(where: { $0.key == food.key || ($0.group == "nuts" && food.group == "nuts") }) {
                foods.append(food)
            }
            leftovers += matched.leftovers
        }
        let brandWords = leftovers.filter { $0.range(of: "[a-z]", options: .regularExpression) != nil }

        var items: [DiaryItem] = []
        if let primary = foods.first {
            // Named as the food itself ("Хліб білий"); the user's words are the title of the meal.
            items.append(primary.item(grams: explicit ?? count * primary.portionGrams, source: source))
            for food in foods.dropFirst() {
                // "кава з молоком" is a splash of milk, not a glass.
                let portion = primary.drink ? min(food.portionGrams, 50) : food.portionGrams
                items.append(food.item(grams: (perPortion ? count : 1) * portion, source: source))
            }
        } else {
            items.append(DiaryItem(name: name, grams: explicit ?? 100 * count, source: .manual))
        }

        var brand: UnknownPart?
        let foodWords = groups.flatMap { $0 }.joined(separator: " ")
        if !brandWords.isEmpty || foods.isEmpty {
            brand = UnknownPart(brand: !brandWords.isEmpty, name: foodWords, index: 0, span: items.count,
                                query: brandWords.isEmpty ? foodWords : brandWords.joined(separator: " "),
                                hint: foods.first?.names["en"], count: count, hasAmount: explicit != nil, text: name,
                                grams: explicit ?? 100 * count, liquid: liquid)
        }
        return Parsed(items: items, brand: brand)
    }

    /// The whole group as one food ("хліб житній", "молоко протеїн"), else word by word.
    private static func match(_ group: [String], userFoods: [BaseFood]) -> (foods: [BaseFood], leftovers: [String]) {
        // The user's own food whose whole name is in the group ("хліба" → their "Хліб" from a label).
        let own = userFoods.filter { food in
            let words = FoodBase.words(food.name)
            return !words.isEmpty && words.allSatisfy { word in group.contains { FoodBase.sameWord(FoodBase.words($0).first ?? $0, word) } }
        }.max { FoodBase.words($0.name).count < FoodBase.words($1.name).count }
        if let own {
            let used = FoodBase.words(own.name)
            let rest = group.filter { word in !used.contains { FoodBase.sameWord(FoodBase.words(word).first ?? word, $0) } }
            guard !rest.isEmpty else { return ([own], []) }
            let more = match(rest, userFoods: [])
            return ([own] + more.foods.filter { $0.key != own.key }, more.leftovers)
        }
        if group.count == 1, let food = alias(group[0]) { return ([food], []) }
        // As one food only when every word is in its name: "ковбасою сиром" is not "Сир кисломолочний".
        if let food = FoodBase.bestMatch(group.joined(separator: " "), threshold: 0.75), covers(food, group) { return ([food], []) }
        var foods: [BaseFood] = []
        var leftovers: [String] = []
        for word in group {
            if let food = alias(word) ?? FoodBase.bestMatch(word, threshold: 0.75) {
                if !foods.contains(where: { $0.key == food.key }) { foods.append(food) }
            } else {
                leftovers.append(word)
            }
        }
        return (foods, leftovers)
    }

    private static func covers(_ food: BaseFood, _ group: [String]) -> Bool {
        let names = food.names.values.flatMap { FoodBase.words($0) }
        return FoodBase.words(group.joined(separator: " ")).allSatisfy { word in names.contains { FoodBase.sameWord(word, $0) } }
    }

    private static func alias(_ word: String) -> BaseFood? {
        let folded = word.folding(options: [.diacriticInsensitive], locale: nil)
        if let key = exactAliases[folded] { return FoodBase.food(key) }
        // Prefixes are folded too: "протеїн" is "протеін" after folding.
        for (prefix, key) in aliases where folded.hasPrefix(prefix.folding(options: [.diacriticInsensitive], locale: nil)) {
            return FoodBase.food(key)
        }
        return nil
    }

    // MARK: Completing

    /// A brand part completed with a product found online (Open Food Facts): the product's
    /// nutrients, the user's amount when given, else the product's serving (a whole package over
    /// 250 g is not a serving, so 100 g) times the count.
    public static func resolve(_ part: UnknownPart, with product: DiaryItem) -> DiaryItem {
        var resolved = product
        resolved.id = 0
        resolved.name = "\(part.text) — \(product.name)"
        resolved.grams = part.hasAmount ? part.grams : part.count * (product.grams <= 250 ? product.grams : 100)
        return resolved
    }

    /// Nutrients for an item nothing recognized: an average mixed meal (≈ 200 kcal per 100 g), or
    /// a sweetened drink when measured in a volume. Marked "≈" in the name for the user to correct.
    /// Items that already have nutrients are returned unchanged.
    public static func approximate(_ item: DiaryItem, drink: Bool = false) -> DiaryItem {
        guard item.per100.isEmpty else { return item }
        var copy = item
        var per100 = Nutrients()
        if drink {
            per100[.kcal] = 40
            per100[.protein] = 1
            per100[.fat] = 0.5
            per100[.carbs] = 9
            per100[.sugars] = 8
            per100[.fluid] = 90
        } else {
            per100[.kcal] = 200
            per100[.protein] = 8
            per100[.fat] = 9
            per100[.saturatedFat] = 3
            per100[.carbs] = 22
            per100[.sugars] = 5
            per100[.fiber] = 2
            per100[.salt] = 1
        }
        copy.per100 = per100
        copy.drink = drink
        copy.source = .text
        copy.name = item.name + " ≈"
        return copy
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
    private static func displayName(_ part: String) -> String {
        let trimmed = part.trimmingCharacters(in: .whitespaces)
        guard let first = trimmed.first else { return trimmed }
        return first.uppercased() + trimmed.dropFirst()
    }
}
