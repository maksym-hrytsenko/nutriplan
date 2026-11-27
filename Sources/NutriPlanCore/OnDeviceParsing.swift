import Foundation

/// Recipe structure from plain recognized text lines (on-device OCR, no AI): title, ingredient
/// lines with quantities, steps. Heuristic by design; the user reviews the result in the editor.
public enum RecipeTextParser {
    static let ingredientHeaders = ["інгредієнти", "інгредієнти:", "ингредиенты", "ingredients", "suroviny", "potřebujeme", "склад", "вам знадобиться", "понадобится"]
    static let stepHeaders = ["приготування", "спосіб приготування", "приготовление", "способ приготовления", "instructions", "method", "directions", "postup", "steps", "кроки"]

    /// Units with their factor to the base unit (grams for mass and volume, pieces for count).
    static let units: [(names: [String], factor: Double, domain: MeasureDomain)] = [
        (["кг", "kg"], 1000, .weight),
        (["г", "гр", "g", "gr", "грам", "грамів", "грамм"], 1, .weight),
        (["л", "l"], 1000, .weight),
        (["мл", "ml"], 1, .weight),
        (["шт", "шт.", "ks", "pcs", "pc"], 1, .count),
        (["ст.л.", "ст. л.", "ст.л", "lžíce", "tbsp"], 15, .weight),
        (["ч.л.", "ч. л.", "ч.л", "lžička", "tsp"], 5, .weight),
        (["склянка", "склянки", "стакан", "hrnek", "cup"], 250, .weight),
    ]

    public struct ParsedLine: Hashable, Sendable {
        public var name: String
        public var quantity: Double
        /// Unit as written ("склянка").
        public var unitNote: String?
        /// Quantity in grams/pieces when the unit is known.
        public var baseQuantity: Double?
        public var domain: MeasureDomain?
    }

    public static func parse(lines rawLines: [String], catalog: [Product]) -> RecognizedRecipe {
        let lines = rawLines.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard !lines.isEmpty else { return RecognizedRecipe(title: "", instructions: "", ingredients: []) }

        var title = ""
        var ingredients: [ParsedLine] = []
        var steps: [String] = []
        enum Section { case unknown, ingredients, steps }
        var section = Section.unknown

        for line in lines {
            let lower = line.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ": "))
            if ingredientHeaders.contains(where: { lower == $0.trimmingCharacters(in: CharacterSet(charactersIn: ":")) }) {
                section = .ingredients; continue
            }
            if stepHeaders.contains(lower) {
                section = .steps; continue
            }
            if title.isEmpty, parseIngredient(line) == nil, !isStep(line) {
                title = line; continue
            }
            switch section {
            case .steps:
                steps.append(line)
            case .ingredients:
                if let parsed = parseIngredient(line) {
                    ingredients.append(parsed)
                } else if isStep(line) {
                    section = .steps
                    steps.append(line)
                } else {
                    // A bullet without a quantity ("сіль за смаком").
                    ingredients.append(ParsedLine(name: cleanBullet(line), quantity: 0, unitNote: nil, baseQuantity: nil, domain: nil))
                }
            case .unknown:
                if let parsed = parseIngredient(line), !isStep(line) {
                    ingredients.append(parsed)
                } else {
                    steps.append(line)
                }
            }
        }

        let matched = ingredients.map { line -> RecognizedRecipe.Ingredient in
            let product = IngredientMatcher.bestMatch(for: line.name, in: catalog)
            let quantity = product.map { convert(line, to: $0) } ?? line.quantity
            return RecognizedRecipe.Ingredient(nameRaw: line.name, quantity: quantity, unitNote: line.unitNote, productID: product?.id)
        }
        return RecognizedRecipe(title: title, instructions: steps.joined(separator: "\n"), ingredients: matched)
    }

    /// Quantity in the product's base unit; converts between pieces and grams with the unit weight.
    static func convert(_ line: ParsedLine, to product: Product) -> Double {
        guard let base = line.baseQuantity, let domain = line.domain else { return line.quantity }
        if domain == product.measureDomain { return base }
        guard let unitWeight = product.avgUnitWeightG, unitWeight > 0 else { return line.quantity }
        return domain == .weight ? (base / unitWeight).rounded(.up) : base * unitWeight
    }

    static func isStep(_ line: String) -> Bool {
        // "1. Розбити яйця…", "2) …", or a long sentence.
        if line.range(of: #"^\d+[\.\)]\s+\D"#, options: .regularExpression) != nil, line.count > 25 { return true }
        return line.count > 60
    }

    static func cleanBullet(_ line: String) -> String {
        line.replacingOccurrences(of: #"^[\-•·*–—]\s*"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    /// "300 г курячого філе", "Яйця — 3 шт", "мука 1,5 склянки", "2 яйця".
    public static func parseIngredient(_ raw: String) -> ParsedLine? {
        let line = cleanBullet(raw)
        guard line.count <= 60 else { return nil }
        let pattern = #"(\d+(?:[.,]\d+)?|½|¼|¾)\s*([^\s\d,;()]+\.?(?:\s?[лl]\.)?)?"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
              let numberRange = Range(match.range(at: 1), in: line) else { return nil }
        let numberText = String(line[numberRange])
        let quantity: Double = switch numberText {
        case "½": 0.5
        case "¼": 0.25
        case "¾": 0.75
        default: Format.parseDecimal(numberText) ?? 0
        }
        var unitNote: String?
        var base: Double?
        var domain: MeasureDomain?
        var consumed = match.range(at: 1)
        if let unitRange = Range(match.range(at: 2), in: line) {
            let unitText = String(line[unitRange]).lowercased()
            if let unit = units.first(where: { $0.names.contains(unitText) || $0.names.contains(unitText.trimmingCharacters(in: CharacterSet(charactersIn: "."))) }) {
                unitNote = String(line[unitRange])
                base = quantity * unit.factor
                domain = unit.domain
                consumed = match.range
            }
        }
        var name = line
        if let range = Range(consumed, in: line) { name.removeSubrange(range) }
        name = name.trimmingCharacters(in: CharacterSet(charactersIn: " -–—:,.\t"))
        guard !name.isEmpty, name.rangeOfCharacter(from: .letters) != nil else { return nil }
        if domain == nil {
            // A bare number counts pieces ("2 яйця").
            base = quantity
            domain = .count
        }
        return ParsedLine(name: name, quantity: quantity, unitNote: unitNote, baseQuantity: base, domain: domain)
    }
}

/// Finds the catalog product for an ingredient name by words of the Czech name, brand and
/// aliases, tolerant to word endings (Ukrainian/Czech declension) and diacritics.
public enum IngredientMatcher {
    public static func bestMatch(for name: String, in catalog: [Product], threshold: Double = 0.5) -> Product? {
        let query = stems(name)
        guard !query.isEmpty else { return nil }
        var best: (Product, Double)?
        for product in catalog where !product.archived {
            let candidates = [product.nameCZ] + (product.aliases ?? "").split(separator: ",").map(String.init)
            for candidate in candidates {
                let words = stems(candidate)
                guard !words.isEmpty else { continue }
                let hits = query.filter { q in words.contains { w in w == q || (min(w.count, q.count) >= 3 && (w.hasPrefix(q) || q.hasPrefix(w))) } }
                let score = Double(hits.count) / Double(max(query.count, words.count))
                if score > (best?.1 ?? 0) { best = (product, score) }
            }
        }
        guard let best, best.1 >= threshold else { return nil }
        return best.0
    }

    /// Lowercased words without diacritics, cut to 4 letters to ignore endings.
    static func stems(_ text: String) -> [String] {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            .components(separatedBy: CharacterSet.letters.inverted)
            .filter { $0.count >= 2 }
            .map { String($0.prefix(4)) }
    }
}
