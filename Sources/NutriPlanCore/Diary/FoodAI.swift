import Foundation
import CryptoKit

/// Tokens a call used, as reported in the response's `usage`.
public struct TokenUsage: Hashable, Sendable, Codable {
    public var input = 0
    public var output = 0
    public var cacheRead = 0
    public var cacheWrite = 0

    public init(input: Int = 0, output: Int = 0, cacheRead: Int = 0, cacheWrite: Int = 0) {
        self.input = input
        self.output = output
        self.cacheRead = cacheRead
        self.cacheWrite = cacheWrite
    }

    /// Cost in USD: cache writes 1.25× input, cache reads at the model's cache price.
    public func cost(_ model: ClaudeModel) -> Double {
        let price = model.pricePerMillion
        let total = Double(input) * price.input + Double(cacheWrite) * price.input * 1.25
            + Double(cacheRead) * model.cacheReadPerMillion + Double(output) * price.output
        return total / 1_000_000
    }
}

/// An AI interpretation of a meal: up to three variants with probabilities and weight ranges.
public struct FoodEstimate: Hashable, Sendable {
    public struct Item: Hashable, Sendable {
        public var item: DiaryItem
        public var gramsMin: Double
        public var gramsMax: Double

        public init(item: DiaryItem, gramsMin: Double, gramsMax: Double) {
            self.item = item
            self.gramsMin = gramsMin
            self.gramsMax = gramsMax
        }
    }

    public struct Variant: Hashable, Sendable, Identifiable {
        public var id: Int
        public var title: String
        public var probability: Double
        public var items: [Item]

        public init(id: Int, title: String, probability: Double, items: [Item]) {
            self.id = id
            self.title = title
            self.probability = probability
            self.items = items
        }

        public var kcal: Double { items.compactMap(\.item.kcal).reduce(0, +) }

        /// Energy range from the items' weight ranges.
        public var kcalRange: ClosedRange<Double> {
            var low = 0.0, high = 0.0
            for item in items {
                let per100 = item.item.per100[.kcal] ?? 0
                low += per100 * item.gramsMin / 100
                high += per100 * item.gramsMax / 100
            }
            return min(low, high)...max(low, high)
        }

        public var gramsRange: ClosedRange<Double> {
            items.reduce(0) { $0 + $1.gramsMin }...items.reduce(0) { $0 + $1.gramsMax }
        }
    }

    public var variants: [Variant]
    public var questions: [String]

    public init(variants: [Variant], questions: [String]) {
        self.variants = variants
        self.questions = questions
    }

    /// Not confident enough: worth asking the stronger model.
    public var isUncertain: Bool { (variants.first?.probability ?? 0) < FoodAI.escalationThreshold }
}

/// Food estimation with Claude: request bodies, the answer schema and parsing. The network call
/// lives in the app target; tests check only requests and parsing (no real API calls in development).
public enum FoodAI {
    /// Changes the cache key when the prompt or the schema change.
    public static let promptVersion = "food-1"
    /// The first, cheap pass; the main model (Settings) refines uncertain answers.
    public static let fastModel = ClaudeModel.haiku55
    public static let escalationThreshold = 0.45
    public static let maxTokens = 8000
    /// Longest side of a food photo sent to the model (about 1 000 input tokens).
    public static let photoMaxSide = 1024.0

    public static var systemPrompt: String {
        Prompts.load("food_estimate") + "\n\nGeneric foods (base_key: name):\n" + baseList
    }

    static var baseList: String {
        FoodBase.foods.map { "\($0.key): \($0.names["en"] ?? $0.key)" }.joined(separator: "\n")
    }

    /// Photo and/or text → request. Only the photo and the user's text are sent, never personal
    /// data from the profile. No prompt caching: meals are logged hours apart, longer than the
    /// cache lives, and every cache write costs 1.25× input (docs/NUTRITION.md). Answers are
    /// cached on the device instead (`cacheKey`).
    public static func body(model: ClaudeModel, imageJPEG: Data?, text: String?, language: String = Localization.effectiveCode) -> [String: Any] {
        var content: [[String: Any]] = []
        if let imageJPEG {
            content.append(["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": imageJPEG.base64EncodedString()]])
        }
        let note = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var request = "Language for names and questions: \(language)."
        if !note.isEmpty { request += "\nDescription: \(note)" }
        if imageJPEG == nil { request += "\nThere is no photo; estimate from the description." }
        content.append(["type": "text", "text": request])
        var body: [String: Any] = [
            "model": model.rawValue,
            "max_tokens": maxTokens,
            "system": systemPrompt,
            "messages": [["role": "user", "content": content]],
            "output_config": [
                // Text is easy; a photo needs more care on portions.
                "effort": imageJPEG == nil ? "low" : "medium",
                "format": ["type": "json_schema", "schema": schema],
            ],
        ]
        if model.supportsServerFallback { body["fallbacks"] = "default" }
        return body
    }

    /// The answer schema (structured outputs: every object closed, every field required).
    public static var schema: [String: Any] {
        let nullableNumber: [String: Any] = ["anyOf": [["type": "number"], ["type": "null"]]]
        let per100Keys = Nutrient.estimated.map(\.rawValue)
        let per100: [String: Any] = [
            "type": "object",
            "properties": Dictionary(uniqueKeysWithValues: per100Keys.map { ($0, nullableNumber) }),
            "required": per100Keys,
            "additionalProperties": false,
        ]
        let item: [String: Any] = [
            "type": "object",
            "properties": [
                "name": ["type": "string"],
                "base_key": ["anyOf": [["type": "string"], ["type": "null"]]],
                "grams": ["type": "number"],
                "grams_min": ["type": "number"],
                "grams_max": ["type": "number"],
                "per100": per100,
                "nova": ["type": "integer"],
                "fruit_veg": ["type": "boolean"],
                "drink": ["type": "boolean"],
            ],
            "required": ["name", "base_key", "grams", "grams_min", "grams_max", "per100", "nova", "fruit_veg", "drink"],
            "additionalProperties": false,
        ]
        let variant: [String: Any] = [
            "type": "object",
            "properties": [
                "title": ["type": "string"],
                "probability": ["type": "number"],
                "items": ["type": "array", "items": item],
            ],
            "required": ["title", "probability", "items"],
            "additionalProperties": false,
        ]
        return [
            "type": "object",
            "properties": [
                "variants": ["type": "array", "items": variant],
                "questions": ["type": "array", "items": ["type": "string"]],
            ],
            "required": ["variants", "questions"],
            "additionalProperties": false,
        ]
    }

    /// Same input, same model, same prompt → the cached answer, no new paid call.
    public static func cacheKey(model: ClaudeModel, imageJPEG: Data?, text: String?) -> String {
        var hasher = SHA256()
        hasher.update(data: Data("\(promptVersion)|\(model.rawValue)|\(Localization.effectiveCode)|".utf8))
        hasher.update(data: Data((text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased().utf8))
        if let imageJPEG { hasher.update(data: imageJPEG) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    // MARK: Parsing

    private struct Answer: Decodable {
        struct Item: Decodable {
            var name: String
            var base_key: String?
            var grams: Double
            var grams_min: Double?
            var grams_max: Double?
            var per100: [String: Double?]?
            var nova: Int?
            var fruit_veg: Bool?
            var drink: Bool?
        }
        struct Variant: Decodable {
            var title: String
            var probability: Double?
            var items: [Item]
        }
        var variants: [Variant]
        var questions: [String]?
    }

    /// The model's JSON text → variants; components found in the food base use its values.
    public static func parseAnswer(_ text: String, source: Accuracy) throws -> FoodEstimate {
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start < end else {
            throw ClaudeAPI.APIError.badJSON
        }
        let answer: Answer
        do {
            answer = try JSONDecoder().decode(Answer.self, from: Data(text[start...end].utf8))
        } catch {
            throw ClaudeAPI.APIError.badJSON
        }
        var variants: [FoodEstimate.Variant] = []
        for variant in answer.variants.prefix(3) {
            let items = variant.items.compactMap { item(from: $0, source: source) }
            guard !items.isEmpty else { continue }
            let title = variant.title.trimmingCharacters(in: .whitespacesAndNewlines)
            variants.append(.init(id: variants.count, title: title.isEmpty ? items[0].item.name : title,
                                  probability: min(1, max(0, variant.probability ?? 0)), items: items))
        }
        variants.sort { $0.probability > $1.probability }
        let sum = variants.reduce(0) { $0 + $1.probability }
        if sum > 1 { variants = variants.map { var v = $0; v.probability /= sum; return v } }
        variants = variants.enumerated().map { var v = $1; v.id = $0; return v }
        let questions = (answer.questions ?? []).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        return FoodEstimate(variants: variants, questions: Array(questions.prefix(2)))
    }

    private static func item(from raw: Answer.Item, source: Accuracy) -> FoodEstimate.Item? {
        let name = raw.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, raw.grams.isFinite, raw.grams > 0 else { return nil }
        var item: DiaryItem
        if let base = FoodBase.food(raw.base_key) {
            // Database values for a known food; the weight is still an estimate.
            item = base.item(grams: raw.grams, source: source)
            item.name = name
        } else {
            var per100 = Nutrients()
            for nutrient in Nutrient.estimated {
                if let value = raw.per100?[nutrient.rawValue] ?? nil { per100[nutrient] = value }
            }
            let nova = raw.nova.map { min(4, max(1, $0)) }
            item = DiaryItem(name: name, grams: raw.grams, per100: per100, nova: nova, fruitVeg: raw.fruit_veg ?? false,
                             drink: raw.drink ?? false, source: source)
        }
        let low = min(raw.grams_min ?? raw.grams, raw.grams)
        let high = max(raw.grams_max ?? raw.grams, raw.grams)
        return FoodEstimate.Item(item: item, gramsMin: max(0, low), gramsMax: high)
    }

    /// Text, usage and estimate of a Messages API response.
    public static func parseResponse(status: Int, data: Data, source: Accuracy) throws -> (estimate: FoodEstimate, answer: String, usage: TokenUsage) {
        let text = try ClaudeAPI.parseResponse(status: status, data: data)
        return (try parseAnswer(text, source: source), text, ClaudeAPI.usage(data))
    }

    // MARK: Test mode

    /// Canned answers for the test mode and the tests: the same parsing path, no request, no cost.
    public static func mockAnswer(photo: Bool) -> String {
        guard let url = Bundle.module.url(forResource: photo ? "food_mock_photo" : "food_mock_text", withExtension: "json"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return "{\"variants\": [], \"questions\": []}" }
        return text
    }
}

extension ClaudeModel {
    /// Server-side fallback on refusals exists for Opus and Sonnet, not for Haiku 5.5.
    public var supportsServerFallback: Bool { self != .haiku55 }

    /// Price of cache reads per million tokens.
    public var cacheReadPerMillion: Double {
        switch self {
        case .opus55: 0.20
        case .sonnet55: 0.10
        case .haiku55: 0.01
        }
    }
}

extension ClaudeAPI {
    /// `usage` of a response; zeros when absent.
    public static func usage(_ data: Data) -> TokenUsage {
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let usage = json?["usage"] as? [String: Any] ?? [:]
        func int(_ key: String) -> Int { (usage[key] as? NSNumber)?.intValue ?? 0 }
        return TokenUsage(input: int("input_tokens"), output: int("output_tokens"),
                          cacheRead: int("cache_read_input_tokens"), cacheWrite: int("cache_creation_input_tokens"))
    }
}
