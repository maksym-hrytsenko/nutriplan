import Foundation
import NutriPlanCore

/// Estimates a meal from a photo and/or text. Claude in normal use, canned answers in the test
/// mode; the app works without either (on-device text parsing, base, barcode, manual entry).
protocol FoodEstimator: Sendable {
    func estimate(imageJPEG: Data?, text: String?, model: ClaudeModel, source: Accuracy) async throws -> (estimate: FoodEstimate, answer: String, usage: TokenUsage)
}

/// Claude Messages API with structured output (`FoodAI.body`).
struct ClaudeFoodEstimator: FoodEstimator {
    var apiKey: String

    func estimate(imageJPEG: Data?, text: String?, model: ClaudeModel, source: Accuracy) async throws -> (estimate: FoodEstimate, answer: String, usage: TokenUsage) {
        guard !apiKey.isEmpty else { throw ClaudeAPI.APIError.missingKey }
        let request = try ClaudeAPI.request(apiKey: apiKey, body: FoodAI.body(model: model, imageJPEG: imageJPEG, text: text))
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw ClaudeAPI.APIError.network(error.localizedDescription)
        }
        return try FoodAI.parseResponse(status: (response as? HTTPURLResponse)?.statusCode ?? 0, data: data, source: source)
    }
}

/// Test mode: the same parsing path with canned answers, no request and no cost.
struct MockFoodEstimator: FoodEstimator {
    func estimate(imageJPEG: Data?, text: String?, model: ClaudeModel, source: Accuracy) async throws -> (estimate: FoodEstimate, answer: String, usage: TokenUsage) {
        try await Task.sleep(nanoseconds: 700_000_000)
        let answer = FoodAI.mockAnswer(photo: imageJPEG != nil)
        return (try FoodAI.parseAnswer(answer, source: source), answer, TokenUsage())
    }
}

/// Barcode → product data from Open Food Facts (one read per new barcode; answers are cached).
enum OpenFoodFactsClient {
    static func fetch(barcode: String) async throws -> Data? {
        guard let request = OpenFoodFacts.request(barcode: barcode) else { return nil }
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        return status == 200 ? data : nil
    }

    /// Name or brand → search results (one request per new query; answers are cached).
    static func search(query: String) async throws -> Data? {
        guard let request = OpenFoodFacts.searchRequest(query: query) else { return nil }
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        return status == 200 ? data : nil
    }
}
