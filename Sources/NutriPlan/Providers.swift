import Foundation
import Security
import UIKit
import Vision
import NutriPlanCore

/// Secrets live only in the Keychain (never in defaults, files or backups).
enum Keychain {
    static let service = "com.mgricenko.nutriplan"
    static let apiKeyAccount = "anthropic-api-key"

    static func read(_ account: String) -> String? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                    kSecAttrAccount as String: account, kSecReturnData as String: true,
                                    kSecMatchLimit as String: kSecMatchLimitOne]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    static func write(_ value: String, account: String) -> Bool {
        delete(account)
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                    kSecAttrAccount as String: account, kSecValueData as String: Data(value.utf8),
                                    kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        return SecItemAdd(query as CFDictionary, nil) == errSecSuccess
    }

    static func delete(_ account: String) {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                    kSecAttrAccount as String: account]
        SecItemDelete(query as CFDictionary)
    }
}

/// One Messages API call (the only network code of the app).
struct ClaudeClient: Sendable {
    var apiKey: String
    var model: String

    func send(_ body: [String: Any]) async throws -> String {
        guard !apiKey.isEmpty else { throw ClaudeAPI.APIError.missingKey }
        let request = try ClaudeAPI.request(apiKey: apiKey, body: body)
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw ClaudeAPI.APIError.network(error.localizedDescription)
        }
        return try ClaudeAPI.parseResponse(status: (response as? HTTPURLResponse)?.statusCode ?? 0, data: data)
    }
}

/// Recipe from a photo with Claude vision: OCR, structure and catalog matching in one call.
struct ClaudeRecipeRecognizer: RecipeRecognizer {
    var client: ClaudeClient

    func recognize(imageJPEG: Data, catalog: [Product]) async throws -> RecognizedRecipe {
        let text = try await client.send(ClaudeAPI.recognitionBody(model: client.model, imageJPEG: imageJPEG, catalog: catalog))
        return try RecognizedRecipe.parse(text, catalogIDs: Set(catalog.map(\.id)))
    }
}

/// Diet rating with the user's system; one automatic retry when the answer breaks the
/// template or is cut off (BOT_SPEC §7.11).
struct ClaudeDietRater: DietRater {
    var client: ClaudeClient

    func rate(input: String) async throws -> String {
        var lastError: Error = ClaudeAPI.APIError.emptyAnswer
        for _ in 0..<2 {
            do {
                let text = try await client.send(ClaudeAPI.ratingBody(model: client.model, summary: input))
                if DietRating.looksValid(text) { return text.trimmingCharacters(in: .whitespacesAndNewlines) }
                lastError = ClaudeAPI.APIError.badJSON
            } catch let error as ClaudeAPI.APIError {
                switch error {
                case .missingKey, .refusal: throw error
                case .http(let status, _) where status == 401 || status == 400: throw error
                default: lastError = error
                }
            }
        }
        throw lastError
    }
}

/// Recipe from a photo without AI: Vision text recognition on the device, then
/// `RecipeTextParser` and `IngredientMatcher` (works offline and free, less precise).
struct OnDeviceRecipeRecognizer: RecipeRecognizer {
    func recognize(imageJPEG: Data, catalog: [Product]) async throws -> RecognizedRecipe {
        guard let image = UIImage(data: imageJPEG)?.cgImage else { return RecognizedRecipe(title: "", instructions: "", ingredients: []) }
        let lines: [String] = try await Task.detached(priority: .userInitiated) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.automaticallyDetectsLanguage = true
            request.recognitionLanguages = ["uk-UA", "ru-RU", "cs-CZ", "en-US"]
            try VNImageRequestHandler(cgImage: image).perform([request])
            // Top to bottom (Vision's y axis points up).
            let observations = (request.results ?? []).sorted { $0.boundingBox.midY > $1.boundingBox.midY }
            return observations.compactMap { $0.topCandidates(1).first?.string }
        }.value
        return RecipeTextParser.parse(lines: lines, catalog: catalog)
    }
}

/// Text lines of a photo (Vision on the device, top to bottom), e.g. a nutrition label.
enum TextRecognizer {
    static func lines(imageJPEG: Data) async throws -> [String] {
        guard let image = UIImage(data: imageJPEG)?.cgImage else { return [] }
        return try await Task.detached(priority: .userInitiated) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = false
            request.automaticallyDetectsLanguage = true
            request.recognitionLanguages = ["cs-CZ", "uk-UA", "ru-RU", "en-US", "de-DE"]
            try VNImageRequestHandler(cgImage: image).perform([request])
            // Rows top to bottom, left to right within a row, so a value follows its name.
            let observations = (request.results ?? []).sorted {
                abs($0.boundingBox.midY - $1.boundingBox.midY) > 0.01 ? $0.boundingBox.midY > $1.boundingBox.midY
                    : $0.boundingBox.minX < $1.boundingBox.minX
            }
            return observations.compactMap { $0.topCandidates(1).first?.string }
        }.value
    }
}

enum ImageTools {
    /// JPEG no larger than `maxSide` px: enough for reading text, cheaper to send.
    static func preparedJPEG(_ data: Data, maxSide: CGFloat = 1568) -> Data? {
        guard let image = UIImage(data: data) else { return nil }
        let scale = min(1, maxSide / max(image.size.width, image.size.height))
        let size = CGSize(width: (image.size.width * scale).rounded(), height: (image.size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let resized = UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        return resized.jpegData(compressionQuality: 0.8)
    }
}
