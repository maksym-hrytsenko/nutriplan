import Foundation
import NutriPlanCore

/// The food diary and the AI answer cache. The diary grows every day, so it is read by date
/// range instead of being part of the in-memory `Library`.
extension NutriStore {
    /// Local calendar day "yyyy-MM-dd" used for range queries.
    public static func dayKey(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    // MARK: Reading

    /// Records eaten on the days from `start` to `end` (inclusive), oldest first.
    public func diaryEntries(from start: Date, to end: Date) throws -> [DiaryEntry] {
        try diaryEntries(where: "day BETWEEN ? AND ?", [Self.dayKey(start), Self.dayKey(end)])
    }

    public func allDiaryEntries() throws -> [DiaryEntry] {
        try diaryEntries(where: "1 = 1", [])
    }

    public func favoriteDiaryEntries() throws -> [DiaryEntry] {
        try diaryEntries(where: "favorite = 1", [])
    }

    /// The latest record of each distinct title (most recent first), for quick re-logging.
    /// Titles are compared without case and diacritics (SQLite's lower() is ASCII-only).
    public func recentDiaryEntries(limit: Int = 30) throws -> [DiaryEntry] {
        let ids = try database.query("SELECT id FROM diary_entries ORDER BY eaten_at DESC, id DESC LIMIT 500")
            .compactMap { $0.first.flatMap { $0 }.flatMap { Int64($0) } }
        guard !ids.isEmpty else { return [] }
        let entries = try diaryEntries(where: "id IN (\(ids.map(String.init).joined(separator: ",")))", [])
        var seen = Set<String>()
        var result: [DiaryEntry] = []
        for entry in entries.sorted(by: { $0.eatenAt > $1.eatenAt }) where seen.insert(NameKey.make(entry.title)).inserted {
            result.append(entry)
            if result.count == limit { break }
        }
        return result
    }

    private func diaryEntries(where condition: String, _ parameters: [Any?]) throws -> [DiaryEntry] {
        let rows = try database.query("""
            SELECT id, eaten_at, meal, title, note, recipe_id, photo, favorite, created_at
            FROM diary_entries WHERE \(condition) ORDER BY eaten_at, id
            """, parameters)
        guard !rows.isEmpty else { return [] }
        let ids = rows.map { int($0[0]) }
        var items: [Int64: [DiaryItem]] = [:]
        for r in try database.query("""
            SELECT id, entry_id, name, grams, per100, nova, fruit_veg, drink, source, food_key, product_id, barcode
            FROM diary_items WHERE entry_id IN (\(ids.map(String.init).joined(separator: ","))) ORDER BY entry_id, position, id
            """) {
            let item = DiaryItem(id: int(r[0]), name: r[2] ?? "", grams: double(r[3]) ?? 0, per100: Nutrients(jsonString: r[4] ?? "{}"),
                                 nova: r[5].flatMap { Int($0) }, fruitVeg: r[6] == "1", drink: r[7] == "1",
                                 source: Accuracy(rawValue: r[8] ?? "") ?? .manual, foodKey: r[9],
                                 productID: r[10].flatMap { Int64($0) }, barcode: r[11])
            items[int(r[1]), default: []].append(item)
        }
        return rows.map { r in
            DiaryEntry(id: int(r[0]), eatenAt: date(r[1]), meal: Meal(rawValue: r[2] ?? ""), title: r[3] ?? "", note: r[4],
                       items: items[int(r[0])] ?? [], recipeID: r[5].flatMap { Int64($0) }, photo: r[6],
                       favorite: r[7] == "1", createdAt: date(r[8]))
        }
    }

    // MARK: Writing

    /// Inserts (id 0) or updates a record with all its items; returns its id.
    @discardableResult
    public func save(_ entry: DiaryEntry) throws -> Int64 {
        try database.transaction { tx in try save(entry, in: tx) }
    }

    private func save(_ entry: DiaryEntry, in tx: SQLiteDatabase.Transaction, keepID: Bool = false) throws -> Int64 {
        var id = entry.id
        let values: [Any?] = [Self.string(entry.eatenAt), Self.dayKey(entry.eatenAt), entry.meal.rawValue, entry.title,
                              nonEmpty(entry.note), entry.recipeID, entry.photo, entry.favorite, Self.string(entry.createdAt)]
        if id == 0 || keepID {
            try tx.run("""
                INSERT INTO diary_entries (\(keepID ? "id, " : "")eaten_at, day, meal, title, note, recipe_id, photo, favorite, created_at)
                VALUES (\(keepID ? "?, " : "")?, ?, ?, ?, ?, ?, ?, ?, ?)
                """, (keepID ? [entry.id] : []) + values)
            if !keepID { id = tx.lastInsertID }
        } else {
            try tx.run("""
                UPDATE diary_entries SET eaten_at = ?, day = ?, meal = ?, title = ?, note = ?, recipe_id = ?, photo = ?,
                    favorite = ?, created_at = ? WHERE id = ?
                """, values + [id])
            try tx.run("DELETE FROM diary_items WHERE entry_id = ?", [id])
        }
        for (index, item) in entry.items.enumerated() {
            try tx.run("""
                INSERT INTO diary_items (entry_id, position, name, grams, per100, nova, fruit_veg, drink, source, food_key, product_id, barcode)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """, [id, index, item.name, max(0, item.grams), item.per100.jsonString, item.nova, item.fruitVeg, item.drink,
                      item.source.rawValue, item.foodKey, item.productID, nonEmpty(item.barcode)])
        }
        return id
    }

    public func deleteDiaryEntry(id: Int64) throws {
        try database.transaction { tx in
            _ = try tx.run("DELETE FROM diary_entries WHERE id = ?", [id])
        }
    }

    public func setFavorite(diaryEntryID: Int64, _ favorite: Bool) throws {
        try database.transaction { tx in
            _ = try tx.run("UPDATE diary_entries SET favorite = ? WHERE id = ?", [favorite, diaryEntryID])
        }
    }

    /// Replaces the whole diary (restore from a backup), keeping record ids.
    public func replaceDiary(with entries: [DiaryEntry]) throws {
        try database.transaction { tx in
            try tx.run("DELETE FROM diary_items")
            try tx.run("DELETE FROM diary_entries")
            let recipeIDs = Set(try tx.run("SELECT id FROM recipes").compactMap { $0.first.flatMap { $0 }.flatMap { Int64($0) } })
            let productIDs = Set(try tx.run("SELECT id FROM products").compactMap { $0.first.flatMap { $0 }.flatMap { Int64($0) } })
            for var entry in entries {
                if let recipeID = entry.recipeID, !recipeIDs.contains(recipeID) { entry.recipeID = nil }
                entry.items = entry.items.map { var item = $0; if let id = item.productID, !productIDs.contains(id) { item.productID = nil }; return item }
                _ = try save(entry, in: tx, keepID: entry.id > 0)
            }
        }
    }

    // MARK: The user's own foods

    public func userFoods() throws -> [UserFood] {
        try database.query("SELECT id, name, per100, portion_g, drink, origin, updated_at FROM user_foods ORDER BY name COLLATE NOCASE").map { r in
            UserFood(id: int(r[0]), name: r[1] ?? "", per100: Nutrients(jsonString: r[2] ?? "{}"), portionGrams: double(r[3]) ?? 100,
                     drink: r[4] == "1", origin: UserFood.Origin(rawValue: r[5] ?? "") ?? .manual, updatedAt: date(r[6]))
        }
    }

    /// Inserts (id 0) or updates a food; returns its id. A new food with the name of an existing
    /// one (case and diacritics ignored) replaces it, so learning the same thing twice keeps one.
    @discardableResult
    public func save(_ food: UserFood) throws -> Int64 {
        var id = food.id
        if id == 0, let existing = try userFoods().first(where: { NameKey.make($0.name) == NameKey.make(food.name) }) {
            id = existing.id
        }
        let values: [Any?] = [food.name, food.per100.jsonString, max(1, food.portionGrams), food.drink, food.origin.rawValue,
                              Self.string(food.updatedAt)]
        return try database.transaction { tx in
            if id == 0 {
                try tx.run("INSERT INTO user_foods (name, per100, portion_g, drink, origin, updated_at) VALUES (?, ?, ?, ?, ?, ?)", values)
                return tx.lastInsertID
            }
            try tx.run("UPDATE user_foods SET name = ?, per100 = ?, portion_g = ?, drink = ?, origin = ?, updated_at = ? WHERE id = ?",
                       values + [id])
            return id
        }
    }

    public func deleteUserFood(id: Int64) throws {
        try database.transaction { tx in _ = try tx.run("DELETE FROM user_foods WHERE id = ?", [id]) }
    }

    public func replaceUserFoods(with foods: [UserFood]) throws {
        try database.transaction { tx in
            try tx.run("DELETE FROM user_foods", [])
            for food in foods {
                try tx.run("INSERT INTO user_foods (id, name, per100, portion_g, drink, origin, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?)",
                           [food.id, food.name, food.per100.jsonString, max(1, food.portionGrams), food.drink, food.origin.rawValue,
                            Self.string(food.updatedAt)])
            }
        }
    }

    // MARK: AI answer cache and usage

    public struct CachedAnswer: Sendable {
        public var answer: String
        public var model: String
    }

    public func cachedAnswer(key: String) throws -> CachedAnswer? {
        guard let row = try database.query("SELECT answer, model FROM ai_cache WHERE key = ?", [key]).first else { return nil }
        return CachedAnswer(answer: row[0] ?? "", model: row[1] ?? "")
    }

    /// Stores a paid answer: reused for the same input, and counted in the usage figures.
    public func storeAnswer(key: String, kind: String, model: String, answer: String, usage: TokenUsage, cost: Double, date: Date = Date()) throws {
        try database.transaction { tx in
            _ = try tx.run("""
                INSERT OR REPLACE INTO ai_cache (key, kind, model, created_at, answer, input_tokens, output_tokens, cost_usd)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                """, [key, kind, model, Self.string(date), answer, usage.input + usage.cacheRead + usage.cacheWrite, usage.output, cost])
        }
    }

    public struct AIUsage: Equatable, Sendable {
        public var requests: Int
        public var costUSD: Double

        public init(requests: Int, costUSD: Double) {
            self.requests = requests
            self.costUSD = costUSD
        }
    }

    /// Kinds of cached answers that were paid AI requests (barcode lookups are free and not counted).
    public static let paidKinds = ["photo", "text"]

    /// Paid requests since a date (cache hits are not requests).
    public func aiUsage(since start: Date) throws -> AIUsage {
        let kinds = Self.paidKinds.map { "'\($0)'" }.joined(separator: ",")
        let row = try database.query("""
            SELECT COUNT(*), COALESCE(SUM(cost_usd), 0) FROM ai_cache WHERE created_at >= ? AND kind IN (\(kinds))
            """, [Self.string(start)]).first
        return AIUsage(requests: Int(row?[0] ?? "0") ?? 0, costUSD: double(row?[1] ?? "0") ?? 0)
    }
}
