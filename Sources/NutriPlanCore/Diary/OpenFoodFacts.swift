import Foundation

/// Product data by barcode from Open Food Facts (open database, ODbL; attribution in the app).
/// One read per scan, cached by the app; the API asks for a custom User-Agent and at most
/// 15 product reads per minute. The network call lives in the app target.
public enum OpenFoodFacts {
    public static let userAgent = "NutriPlan/1.0 (iOS; personal meal planner)"
    public static let attribution = "Open Food Facts (ODbL)"

    static let fields = "code,product_name,product_name_cs,product_name_uk,product_name_en,brands,product_quantity,serving_quantity,nutriments,nova_group,categories_tags"

    public static func url(barcode: String) -> URL? {
        let digits = barcode.filter(\.isNumber)
        guard (8...14).contains(digits.count) else { return nil }
        return URL(string: "https://world.openfoodfacts.org/api/v3/product/\(digits)?fields=\(fields)")
    }

    public static func request(barcode: String) -> URLRequest? {
        guard let url = url(barcode: barcode) else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        return request
    }

    /// Search by name or brand ("Madeta eidam", "Nutella"). The API allows about 10 searches
    /// per minute, so the app searches only for parts the food base does not know, and caches.
    public static func searchRequest(query: String, pageSize: Int = 10) -> URLRequest? {
        let terms = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard terms.count >= 2 else { return nil }
        var components = URLComponents(string: "https://world.openfoodfacts.org/cgi/search.pl")
        components?.queryItems = [
            URLQueryItem(name: "search_terms", value: terms),
            URLQueryItem(name: "search_simple", value: "1"),
            URLQueryItem(name: "action", value: "process"),
            URLQueryItem(name: "json", value: "1"),
            URLQueryItem(name: "page_size", value: String(pageSize)),
            URLQueryItem(name: "fields", value: fields),
        ]
        guard let url = components?.url else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        return request
    }

    /// Search results that carry at least the energy per 100 g.
    public static func parseSearch(_ data: Data) -> [DiaryItem] {
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let products = json["products"] as? [[String: Any]] else { return [] }
        return products.compactMap { product in
            guard let item = item(from: product, barcode: (product["code"] as? String) ?? ""), item.per100[.kcal] != nil else {
                return nil
            }
            return item
        }
    }

    /// The product as a diary item (per 100 g from the label, a serving or the package as the
    /// weight), or nil when the product is unknown.
    public static func parse(_ data: Data, barcode: String) -> DiaryItem? {
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let product = json["product"] as? [String: Any] else { return nil }
        return item(from: product, barcode: barcode)
    }

    static func item(from product: [String: Any], barcode: String) -> DiaryItem? {
        let lang = Localization.effectiveCode
        let name = [product["product_name_\(lang)"], product["product_name_cs"], product["product_name"], product["product_name_en"]]
            .compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
        guard let name else { return nil }
        let brand = (product["brands"] as? String)?.split(separator: ",").first.map { $0.trimmingCharacters(in: .whitespaces) }
        let nutriments = product["nutriments"] as? [String: Any] ?? [:]
        func value(_ key: String) -> Double? {
            if let number = nutriments[key] as? NSNumber { return number.doubleValue }
            if let text = nutriments[key] as? String { return Double(text) }
            return nil
        }
        var per100 = Nutrients()
        per100[.kcal] = value("energy-kcal_100g") ?? value("energy_100g").map { $0 / 4.184 }
        per100[.protein] = value("proteins_100g")
        per100[.fat] = value("fat_100g")
        per100[.saturatedFat] = value("saturated-fat_100g")
        per100[.transFat] = value("trans-fat_100g")
        per100[.carbs] = value("carbohydrates_100g")
        per100[.sugars] = value("sugars_100g")
        per100[.addedSugars] = value("added-sugars_100g")
        per100[.fiber] = value("fiber_100g")
        per100[.salt] = value("salt_100g") ?? value("sodium_100g").map { $0 * 2.5 }
        // Open Food Facts stores minerals and vitamins in grams per 100 g.
        per100[.potassium] = value("potassium_100g").map { $0 * 1000 }
        per100[.calcium] = value("calcium_100g").map { $0 * 1000 }
        per100[.iron] = value("iron_100g").map { $0 * 1000 }
        per100[.vitaminD] = value("vitamin-d_100g").map { $0 * 1_000_000 }
        per100[.caffeine] = value("caffeine_100g").map { $0 * 1000 }
        // Alcohol is % vol; ethanol weighs 0.789 g/ml.
        per100[.alcohol] = value("alcohol_100g").map { $0 * 0.789 }

        let tags = product["categories_tags"] as? [String] ?? []
        let drink = tags.contains("en:beverages")
        if drink {
            let solids = [per100[.carbs], per100[.protein], per100[.fat], per100[.alcohol]].compactMap { $0 }.reduce(0, +)
            per100[.fluid] = max(0, 100 - solids)
        }
        let fruitVeg = !drink && tags.contains { ["en:fruits", "en:vegetables", "en:fresh-fruits", "en:fresh-vegetables", "en:legumes"].contains($0) }
        let nova = (product["nova_group"] as? NSNumber)?.intValue
        let serving = (product["serving_quantity"] as? NSNumber)?.doubleValue ?? Double(product["serving_quantity"] as? String ?? "")
        let package = (product["product_quantity"] as? NSNumber)?.doubleValue ?? Double(product["product_quantity"] as? String ?? "")
        let grams = [serving, package].compactMap { $0 }.first { $0 > 0 && $0 <= 2000 } ?? 100
        let title = brand.map { "\(name) (\($0))" } ?? name
        return DiaryItem(name: title, grams: grams, per100: per100, nova: nova.map { min(4, max(1, $0)) }, fruitVeg: fruitVeg,
                         drink: drink, source: per100.isEmpty ? .manual : .label, barcode: barcode.filter(\.isNumber))
    }
}
