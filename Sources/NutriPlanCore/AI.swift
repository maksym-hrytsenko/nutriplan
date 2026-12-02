import Foundation

// MARK: - Prompts

/// Prompts for the model live in `Resources/Prompts/*.md`; no copies elsewhere.
public enum Prompts {
    public static var recipeRecognition: String { load("recipe_recognition") }
    /// The user's rating system verbatim (BOT_SPEC §6) plus the adaptation to a whole diet.
    public static var dietRating: String { load("diet_rating") }

    static func load(_ name: String) -> String {
        guard let url = Bundle.module.url(forResource: name, withExtension: "md"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return "" }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - Models and requests

/// Claude models offered in Settings, with prices per million tokens (input, output) for the hint.
public enum ClaudeModel: String, CaseIterable, Sendable {
    case opus55 = "claude-opus-5-5"
    case sonnet55 = "claude-sonnet-5-5"
    case haiku55 = "claude-haiku-5-5"

    public static let `default` = ClaudeModel.opus55

    public var title: String {
        switch self {
        case .opus55: "Claude Opus 5.5"
        case .sonnet55: "Claude Sonnet 5.5"
        case .haiku55: "Claude Haiku 5.5"
        }
    }

    public var pricePerMillion: (input: Double, output: Double) {
        switch self {
        case .opus55: (4, 20)
        case .sonnet55: (2, 10)
        case .haiku55: (0.1, 0.5)
        }
    }
}

/// Building and parsing of Messages API calls. The network call itself is in the app target;
/// tests check only what is sent and how answers are read (no real API calls in development).
public enum ClaudeAPI {
    public static let endpoint = URL(string: "https://api.anthropic.com/v1/messages")!
    public static let version = "2026-10-21"
    /// Server-side fallback on a policy refusal, routed by refusal category.
    public static let fallbackBeta = "server-side-fallback-2026-07-01"
    public static let maxTokens = 16000

    public enum APIError: Error, Equatable, Sendable {
        case missingKey
        case http(status: Int, message: String)
        case refusal
        case truncated
        case emptyAnswer
        case badJSON
        case network(String)
    }

    /// The request body: no sampling parameters (`temperature`/`top_p`/`top_k` are rejected
    /// on this API version), adaptive thinking by default, fallback on refusals where the model
    /// has one (Haiku 5.5 has none).
    public static func body(model: String, system: String, content: [[String: Any]]) -> [String: Any] {
        var body: [String: Any] = [
            "model": model,
            "max_tokens": maxTokens,
            "system": system,
            "messages": [["role": "user", "content": content]],
        ]
        if ClaudeModel(rawValue: model)?.supportsServerFallback ?? true { body["fallbacks"] = "default" }
        return body
    }

    public static func request(apiKey: String, body: [String: Any]) throws -> URLRequest {
        var request = URLRequest(url: endpoint, timeoutInterval: 300)
        request.httpMethod = "POST"
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue(version, forHTTPHeaderField: "anthropic-version")
        if body["fallbacks"] != nil { request.setValue(fallbackBeta, forHTTPHeaderField: "anthropic-beta") }
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        return request
    }

    /// Recipe photo + the whole catalog in the prompt (hundreds of products fit, BOT_SPEC §2, §5.2).
    public static func recognitionBody(model: String, imageJPEG: Data, catalog: [Product]) -> [String: Any] {
        body(model: model, system: Prompts.recipeRecognition, content: [
            ["type": "text", "text": "Product catalog:\n" + catalogContext(catalog)],
            ["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": imageJPEG.base64EncodedString()]],
            ["type": "text", "text": "Read the recipe from the image and return JSON as instructed."],
        ])
    }

    public static func ratingBody(model: String, summary: String) -> [String: Any] {
        body(model: model, system: Prompts.dietRating, content: [["type": "text", "text": summary]])
    }

    static func catalogContext(_ products: [Product]) -> String {
        let lines = products.filter { !$0.archived }.map { p in
            "id=\(p.id); name_cz=\(p.nameCZ); brand=\(p.brand ?? "-"); domain=\(p.measureDomain.rawValue); package_size=\(Format.editable(p.packageSize))"
        }
        return lines.isEmpty ? "(empty catalog)" : lines.joined(separator: "\n")
    }

    /// Text of a response, or the error it stands for.
    public static func parseResponse(status: Int, data: Data) throws -> String {
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        guard status == 200 else {
            let message = ((json?["error"] as? [String: Any])?["message"] as? String) ?? String(decoding: data.prefix(300), as: UTF8.self)
            throw APIError.http(status: status, message: message)
        }
        guard let json else { throw APIError.badJSON }
        switch json["stop_reason"] as? String {
        case "refusal": throw APIError.refusal
        case "max_tokens": throw APIError.truncated
        default: break
        }
        let blocks = json["content"] as? [[String: Any]] ?? []
        let text = blocks.filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }.joined()
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw APIError.emptyAnswer }
        return text
    }
}

// MARK: - Recipe recognition

/// What a recognizer returns before the user reviews it (BOT_SPEC §4.4, §5.2).
public struct RecognizedRecipe: Hashable, Sendable {
    public struct Ingredient: Hashable, Sendable {
        public var nameRaw: String
        public var quantity: Double
        public var unitNote: String?
        public var productID: Int64?

        public init(nameRaw: String, quantity: Double, unitNote: String?, productID: Int64?) {
            self.nameRaw = nameRaw
            self.quantity = quantity
            self.unitNote = unitNote
            self.productID = productID
        }
    }

    public enum Outcome: Hashable, Sendable {
        case success
        /// Something recognized, but no ingredients or no steps (BOT_SPEC §7.2).
        case partial(missingIngredients: Bool, missingSteps: Bool)
        /// Nothing meaningful (BOT_SPEC §7.1).
        case failure
    }

    public var title: String
    public var instructions: String
    public var ingredients: [Ingredient]

    public init(title: String, instructions: String, ingredients: [Ingredient]) {
        self.title = title
        self.instructions = instructions
        self.ingredients = ingredients
    }

    public var outcome: Outcome {
        let hasTitle = !title.isEmpty, hasSteps = !instructions.isEmpty, hasIngredients = !ingredients.isEmpty
        if !hasTitle && !hasSteps && !hasIngredients { return .failure }
        if hasSteps && hasIngredients && hasTitle { return .success }
        return .partial(missingIngredients: !hasIngredients, missingSteps: !hasSteps)
    }

    /// Ingredients as recipe rows for the editor.
    public var recipeIngredients: [RecipeIngredient] {
        ingredients.enumerated().map { index, item in
            RecipeIngredient(productID: item.productID, nameRaw: item.nameRaw, quantity: item.quantity,
                             unitNote: item.unitNote, position: index)
        }
    }

    /// Parses the model's JSON (tolerates a ```json fence). Product ids missing from the
    /// catalog become nil: the model must not invent products (BOT_SPEC §5.2).
    public static func parse(_ text: String, catalogIDs: Set<Int64>) throws -> RecognizedRecipe {
        var cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("```") {
            cleaned = cleaned.replacingOccurrences(of: #"^```[a-zA-Z]*\n?"#, with: "", options: .regularExpression)
            cleaned = cleaned.replacingOccurrences(of: #"\n?```$"#, with: "", options: .regularExpression)
        }
        if let start = cleaned.firstIndex(of: "{"), let end = cleaned.lastIndex(of: "}"), start < end {
            cleaned = String(cleaned[start...end])
        }
        guard let data = cleaned.data(using: .utf8),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw ClaudeAPI.APIError.badJSON
        }
        func string(_ value: Any?) -> String {
            (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        }
        func number(_ value: Any?) -> Double? {
            if let n = value as? NSNumber { return n.doubleValue }
            if let s = value as? String { return Format.parseDecimal(s) }
            return nil
        }
        let items = (json["ingredients"] as? [[String: Any]] ?? []).compactMap { item -> Ingredient? in
            let name = string(item["name_raw"] ?? item["ingredient_name_raw"])
            guard !name.isEmpty else { return nil }
            let id = number(item["product_id"]).map { Int64($0) }.flatMap { catalogIDs.contains($0) ? $0 : nil }
            let unit = string(item["unit_note"])
            return Ingredient(nameRaw: name, quantity: number(item["quantity"]) ?? 0, unitNote: unit.isEmpty ? nil : unit, productID: id)
        }
        return RecognizedRecipe(title: string(json["title"]), instructions: string(json["instructions"]), ingredients: items)
    }
}

// MARK: - Diet rating

public enum DietRating {
    /// Aggregated data sent with the rating prompt (BOT_SPEC §5.4 step 5). In Ukrainian, like
    /// the prompt itself, so that the answer comes in the same language as the rating system.
    public static func input(_ s: NutritionSummary) -> String {
        let dates = s.dates.map(Format.dayMonth).joined(separator: ", ")
        func n(_ value: Double) -> String { String(Int(value.rounded())) }
        var lines = [
            "Вибірка: \(s.orderCount) замовл. (\(dates.isEmpty ? "-" : dates)), страв: \(s.dishCount), приготувань: \(s.cookingCount), днів: \(s.days).",
            "Сумарно за період: \(n(s.calories)) ккал, білки \(n(s.protein)) г, жири \(n(s.fat)) г, вуглеводи \(n(s.carbs)) г.",
            "У середньому на день: \(n(s.perDay(s.calories))) ккал, білки \(n(s.perDay(s.protein))) г, жири \(n(s.perDay(s.fat))) г, вуглеводи \(n(s.perDay(s.carbs))) г.",
        ]
        if s.isIncomplete {
            lines.append("Увага: дані неповні для \(s.missingCount) позицій, оцінка приблизна.")
        }
        lines.append("Оціни цей раціон за системою вище.")
        return lines.joined(separator: "\n")
    }

    /// The full text to paste into the Claude app when the API is not set up.
    public static func manualPrompt(_ summary: NutritionSummary) -> String {
        Prompts.dietRating + "\n\n---\n\n" + input(summary)
    }

    /// The answer follows the template (BOT_SPEC §7.11): the Q/S/R lines and a verdict.
    public static func looksValid(_ text: String) -> Bool {
        let required = ["Q:", "S:", "R:", "Вердикт"]
        return required.allSatisfy { text.contains($0) }
    }
}

// MARK: - Providers

/// Turns a recipe photo into a draft recipe. Implemented by the Claude API (vision) and by
/// on-device text recognition; the app works with either (or with none: manual entry).
public protocol RecipeRecognizer: Sendable {
    func recognize(imageJPEG: Data, catalog: [Product]) async throws -> RecognizedRecipe
}

/// Rates a diet with the user's rating system.
public protocol DietRater: Sendable {
    func rate(input: String) async throws -> String
}

/// Links into the shop for a product: its own page, else a search by the Czech name.
public enum TescoLinks {
    public static let defaultSearchTemplate = "https://nakup.itesco.cz/groceries/cs-CZ/search?query={query}"

    public static func url(for product: Product, template: String = defaultSearchTemplate) -> URL? {
        if let direct = product.tescoURL, let url = URL(string: direct), url.scheme?.hasPrefix("http") == true {
            return url
        }
        let query = product.nameCZ.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed.subtracting(CharacterSet(charactersIn: "&+="))) ?? ""
        let base = template.contains("{query}") ? template : defaultSearchTemplate
        return URL(string: base.replacingOccurrences(of: "{query}", with: query))
    }
}
