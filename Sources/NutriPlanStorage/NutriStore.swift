import Foundation
import NutriPlanCore

/// The SQLite store (`nutriplan.sqlite` in the module's storage directory). Tables follow the
/// bot's data model (BOT_SPEC §3) with the app additions described in docs/DATA_MODEL.md.
/// The whole library is small (hundreds of products), so reads load it at once.
public final class NutriStore: @unchecked Sendable {
    public static let fileName = "nutriplan.sqlite"
    public static let schemaVersion = 3

    public let database: SQLiteDatabase
    public let directory: URL

    public init(directory: URL) throws {
        self.directory = directory
        database = try SQLiteDatabase(url: directory.appendingPathComponent(Self.fileName))
        try migrate()
    }

    // MARK: Schema

    private func migrate() throws {
        let version = Int(try database.query("PRAGMA user_version").first?.first.flatMap { $0 } ?? "0") ?? 0
        if version < 1 {
            try database.execute("""
            CREATE TABLE IF NOT EXISTS products (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                name_cz TEXT NOT NULL,
                brand TEXT,
                measure_domain TEXT NOT NULL CHECK (measure_domain IN ('weight', 'count')),
                package_size REAL NOT NULL CHECK (package_size > 0),
                avg_unit_weight_g REAL,
                price_czk REAL,
                calories_per_100 REAL,
                protein_per_100 REAL,
                fat_per_100 REAL,
                carbs_per_100 REAL,
                category TEXT,
                aliases TEXT,
                tesco_url TEXT,
                archived INTEGER NOT NULL DEFAULT 0,
                updated_at TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS recipes (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                title TEXT NOT NULL,
                instructions TEXT NOT NULL DEFAULT '',
                tags TEXT NOT NULL DEFAULT '',
                archived INTEGER NOT NULL DEFAULT 0,
                created_at TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS recipe_ingredients (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                recipe_id INTEGER NOT NULL REFERENCES recipes(id) ON DELETE CASCADE,
                product_id INTEGER REFERENCES products(id) ON DELETE SET NULL,
                ingredient_name_raw TEXT NOT NULL,
                quantity REAL NOT NULL,
                unit_note TEXT,
                position INTEGER NOT NULL DEFAULT 0
            );
            CREATE TABLE IF NOT EXISTS orders (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                created_at TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS order_dishes (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                order_id INTEGER NOT NULL REFERENCES orders(id) ON DELETE CASCADE,
                recipe_id INTEGER NOT NULL REFERENCES recipes(id),
                times_per_week INTEGER NOT NULL CHECK (times_per_week > 0),
                UNIQUE (order_id, recipe_id)
            );
            CREATE TABLE IF NOT EXISTS order_shopping_items (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                order_id INTEGER NOT NULL REFERENCES orders(id) ON DELETE CASCADE,
                product_id INTEGER NOT NULL REFERENCES products(id),
                quantity_needed REAL NOT NULL,
                package_count INTEGER NOT NULL,
                quantity_to_buy REAL NOT NULL,
                unit_price_snapshot REAL,
                line_total_snapshot REAL,
                checked INTEGER NOT NULL DEFAULT 0
            );
            CREATE TABLE IF NOT EXISTS analyses (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                created_at TEXT NOT NULL,
                order_ids TEXT NOT NULL,
                input_text TEXT NOT NULL,
                result_text TEXT NOT NULL,
                source TEXT NOT NULL,
                model TEXT
            );
            CREATE INDEX IF NOT EXISTS idx_recipe_ingredients_recipe ON recipe_ingredients(recipe_id);
            CREATE INDEX IF NOT EXISTS idx_order_dishes_order ON order_dishes(order_id);
            CREATE INDEX IF NOT EXISTS idx_order_shopping_items_order ON order_shopping_items(order_id);
            PRAGMA user_version = 1;
            """)
        }
        if version < 2 {
            // Food diary, AI answer cache, extended product nutrition, recipe portions.
            try database.execute("""
            ALTER TABLE products ADD COLUMN barcode TEXT;
            ALTER TABLE products ADD COLUMN fiber_per_100 REAL;
            ALTER TABLE products ADD COLUMN sugars_per_100 REAL;
            ALTER TABLE products ADD COLUMN saturated_fat_per_100 REAL;
            ALTER TABLE products ADD COLUMN salt_per_100 REAL;
            ALTER TABLE recipes ADD COLUMN servings REAL NOT NULL DEFAULT 1;
            CREATE TABLE IF NOT EXISTS diary_entries (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                eaten_at TEXT NOT NULL,
                day TEXT NOT NULL,
                meal TEXT NOT NULL,
                title TEXT NOT NULL,
                note TEXT,
                recipe_id INTEGER REFERENCES recipes(id) ON DELETE SET NULL,
                photo TEXT,
                favorite INTEGER NOT NULL DEFAULT 0,
                created_at TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS diary_items (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                entry_id INTEGER NOT NULL REFERENCES diary_entries(id) ON DELETE CASCADE,
                position INTEGER NOT NULL DEFAULT 0,
                name TEXT NOT NULL,
                grams REAL NOT NULL,
                per100 TEXT NOT NULL DEFAULT '{}',
                nova INTEGER,
                fruit_veg INTEGER NOT NULL DEFAULT 0,
                drink INTEGER NOT NULL DEFAULT 0,
                source TEXT NOT NULL,
                food_key TEXT,
                product_id INTEGER REFERENCES products(id) ON DELETE SET NULL,
                barcode TEXT
            );
            CREATE TABLE IF NOT EXISTS ai_cache (
                key TEXT PRIMARY KEY,
                kind TEXT NOT NULL,
                model TEXT NOT NULL,
                created_at TEXT NOT NULL,
                answer TEXT NOT NULL,
                input_tokens INTEGER NOT NULL DEFAULT 0,
                output_tokens INTEGER NOT NULL DEFAULT 0,
                cost_usd REAL NOT NULL DEFAULT 0
            );
            CREATE INDEX IF NOT EXISTS idx_diary_entries_day ON diary_entries(day);
            CREATE INDEX IF NOT EXISTS idx_diary_items_entry ON diary_items(entry_id);
            CREATE INDEX IF NOT EXISTS idx_products_barcode ON products(barcode);
            PRAGMA user_version = 2;
            """)
        }
        if version < 3 {
            // The user's own foods: learned from Open Food Facts or the AI, typed, or read from labels.
            try database.execute("""
            CREATE TABLE IF NOT EXISTS user_foods (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                name TEXT NOT NULL,
                per100 TEXT NOT NULL DEFAULT '{}',
                portion_g REAL NOT NULL DEFAULT 100,
                drink INTEGER NOT NULL DEFAULT 0,
                origin TEXT NOT NULL,
                updated_at TEXT NOT NULL
            );
            PRAGMA user_version = 3;
            """)
        }
    }

    // MARK: Loading

    public func load() throws -> Library {
        let products = try database.query("""
            SELECT id, name_cz, brand, measure_domain, package_size, avg_unit_weight_g, price_czk,
                   calories_per_100, protein_per_100, fat_per_100, carbs_per_100, category, aliases,
                   tesco_url, archived, updated_at, barcode, fiber_per_100, sugars_per_100, saturated_fat_per_100, salt_per_100
            FROM products ORDER BY name_cz COLLATE NOCASE
            """).map { r in
            Product(id: int(r[0]), nameCZ: r[1] ?? "", brand: r[2], measureDomain: MeasureDomain(rawValue: r[3] ?? "") ?? .weight,
                    packageSize: double(r[4]) ?? 1, avgUnitWeightG: double(r[5]), priceCZK: double(r[6]),
                    caloriesPer100: double(r[7]), proteinPer100: double(r[8]), fatPer100: double(r[9]),
                    carbsPer100: double(r[10]), category: r[11], aliases: r[12], tescoURL: r[13],
                    archived: r[14] == "1", updatedAt: date(r[15]), barcode: r[16], fiberPer100: double(r[17]),
                    sugarsPer100: double(r[18]), saturatedFatPer100: double(r[19]), saltPer100: double(r[20]))
        }

        var ingredients: [Int64: [RecipeIngredient]] = [:]
        for r in try database.query("SELECT id, recipe_id, product_id, ingredient_name_raw, quantity, unit_note, position FROM recipe_ingredients ORDER BY recipe_id, position, id") {
            let item = RecipeIngredient(id: int(r[0]), recipeID: int(r[1]), productID: r[2].map { Int64($0) ?? 0 },
                                        nameRaw: r[3] ?? "", quantity: double(r[4]) ?? 0, unitNote: r[5], position: Int(r[6] ?? "0") ?? 0)
            ingredients[item.recipeID, default: []].append(item)
        }
        let recipes = try database.query("SELECT id, title, instructions, tags, archived, created_at, servings FROM recipes ORDER BY title COLLATE NOCASE").map { r in
            Recipe(id: int(r[0]), title: r[1] ?? "", instructions: r[2] ?? "", tags: r[3] ?? "", archived: r[4] == "1",
                   createdAt: date(r[5]), ingredients: ingredients[int(r[0])] ?? [], servings: double(r[6]) ?? 1)
        }

        var dishes: [Int64: [PlannedDish]] = [:]
        for r in try database.query("SELECT order_id, recipe_id, times_per_week FROM order_dishes ORDER BY id") {
            dishes[int(r[0]), default: []].append(PlannedDish(recipeID: int(r[1]), times: Int(r[2] ?? "1") ?? 1))
        }
        var items: [Int64: [ShoppingItem]] = [:]
        for r in try database.query("""
            SELECT id, order_id, product_id, quantity_needed, package_count, quantity_to_buy,
                   unit_price_snapshot, line_total_snapshot, checked
            FROM order_shopping_items ORDER BY id
            """) {
            items[int(r[1]), default: []].append(ShoppingItem(
                id: int(r[0]), productID: int(r[2]), quantityNeeded: double(r[3]) ?? 0, packageCount: Int(r[4] ?? "0") ?? 0,
                quantityToBuy: double(r[5]) ?? 0, unitPriceSnapshot: double(r[6]), lineTotalSnapshot: double(r[7]), checked: r[8] == "1"))
        }
        let orders = try database.query("SELECT id, created_at FROM orders ORDER BY created_at DESC, id DESC").map { r in
            Order(id: int(r[0]), createdAt: date(r[1]), dishes: dishes[int(r[0])] ?? [], items: items[int(r[0])] ?? [])
        }

        let analyses = try database.query("SELECT id, created_at, order_ids, input_text, result_text, source, model FROM analyses ORDER BY created_at DESC, id DESC").map { r in
            Analysis(id: int(r[0]), createdAt: date(r[1]),
                     orderIDs: (r[2] ?? "").split(separator: ",").compactMap { Int64($0) },
                     inputText: r[3] ?? "", resultText: r[4] ?? "",
                     source: Analysis.Source(rawValue: r[5] ?? "") ?? .manual, model: r[6])
        }
        return Library(products: products, recipes: recipes, orders: orders, analyses: analyses)
    }

    // MARK: Products

    /// Inserts (id 0) or updates a product; returns its id.
    @discardableResult
    public func save(_ product: Product) throws -> Int64 {
        try database.transaction { tx in try save(product, in: tx) }
    }

    private func save(_ p: Product, in tx: SQLiteDatabase.Transaction) throws -> Int64 {
        let values: [Any?] = [p.nameCZ, nonEmpty(p.brand), p.measureDomain.rawValue, p.packageSize,
                              p.measureDomain == .count ? p.avgUnitWeightG : nil, p.priceCZK, p.caloriesPer100,
                              p.proteinPer100, p.fatPer100, p.carbsPer100, nonEmpty(p.category), nonEmpty(p.aliases),
                              nonEmpty(p.tescoURL), p.archived, Self.string(Date()), nonEmpty(p.barcode), p.fiberPer100,
                              p.sugarsPer100, p.saturatedFatPer100, p.saltPer100]
        if p.id == 0 {
            try tx.run("""
                INSERT INTO products (name_cz, brand, measure_domain, package_size, avg_unit_weight_g, price_czk,
                    calories_per_100, protein_per_100, fat_per_100, carbs_per_100, category, aliases, tesco_url, archived, updated_at,
                    barcode, fiber_per_100, sugars_per_100, saturated_fat_per_100, salt_per_100)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """, values)
            return tx.lastInsertID
        }
        try tx.run("""
            UPDATE products SET name_cz = ?, brand = ?, measure_domain = ?, package_size = ?, avg_unit_weight_g = ?,
                price_czk = ?, calories_per_100 = ?, protein_per_100 = ?, fat_per_100 = ?, carbs_per_100 = ?,
                category = ?, aliases = ?, tesco_url = ?, archived = ?, updated_at = ?,
                barcode = ?, fiber_per_100 = ?, sugars_per_100 = ?, saturated_fat_per_100 = ?, salt_per_100 = ?
            WHERE id = ?
            """, values + [p.id])
        return p.id
    }

    public enum RemoveResult: Equatable, Sendable {
        case deleted
        /// Still referenced by recipes or orders: hidden instead, history stays intact.
        case archived
    }

    public func remove(productID: Int64) throws -> RemoveResult {
        try database.transaction { tx in
            let used = try tx.run("""
                SELECT (SELECT COUNT(*) FROM recipe_ingredients WHERE product_id = ?) +
                       (SELECT COUNT(*) FROM order_shopping_items WHERE product_id = ?)
                """, [productID, productID]).first?.first.flatMap { $0 }.flatMap { Int($0) } ?? 0
            if used > 0 {
                try tx.run("UPDATE products SET archived = 1, updated_at = ? WHERE id = ?", [Self.string(Date()), productID])
                return .archived
            }
            try tx.run("DELETE FROM products WHERE id = ?", [productID])
            return .deleted
        }
    }

    public struct ImportSummary: Equatable, Sendable {
        public var added = 0
        public var updated = 0
    }

    /// Adds new products and updates existing ones with the same name and brand.
    public func importProducts(_ products: [Product]) throws -> ImportSummary {
        let existing = Dictionary(try load().products.map { (ProductCSV.key($0), $0) }, uniquingKeysWith: { first, _ in first })
        return try database.transaction { tx in
            var summary = ImportSummary()
            for var product in products {
                if let current = existing[ProductCSV.key(product)] {
                    product.id = current.id
                    product.archived = false
                    product.tescoURL = product.tescoURL ?? current.tescoURL
                    product.aliases = product.aliases ?? current.aliases
                    summary.updated += 1
                } else {
                    product.id = 0
                    summary.added += 1
                }
                _ = try save(product, in: tx)
            }
            return summary
        }
    }

    // MARK: Recipes

    /// Inserts (id 0) or updates a recipe with all its ingredients; returns its id.
    @discardableResult
    public func save(_ recipe: Recipe) throws -> Int64 {
        try database.transaction { tx in try save(recipe, in: tx) }
    }

    private func save(_ recipe: Recipe, in tx: SQLiteDatabase.Transaction) throws -> Int64 {
        var id = recipe.id
        if id == 0 {
            try tx.run("INSERT INTO recipes (title, instructions, tags, archived, created_at, servings) VALUES (?, ?, ?, ?, ?, ?)",
                       [recipe.title, recipe.instructions, recipe.tags, recipe.archived, Self.string(recipe.createdAt), recipe.servings])
            id = tx.lastInsertID
        } else {
            try tx.run("UPDATE recipes SET title = ?, instructions = ?, tags = ?, archived = ?, servings = ? WHERE id = ?",
                       [recipe.title, recipe.instructions, recipe.tags, recipe.archived, recipe.servings, id])
            try tx.run("DELETE FROM recipe_ingredients WHERE recipe_id = ?", [id])
        }
        for (index, item) in recipe.ingredients.enumerated() {
            try tx.run("""
                INSERT INTO recipe_ingredients (recipe_id, product_id, ingredient_name_raw, quantity, unit_note, position)
                VALUES (?, ?, ?, ?, ?, ?)
                """, [id, item.productID, item.nameRaw, item.quantity, nonEmpty(item.unitNote), index])
        }
        return id
    }

    // MARK: Update files

    /// Applies an update file (`LibraryUpdate`) in one transaction: products first, so recipes can
    /// point at products the same file adds. Never removes anything.
    @discardableResult
    public func apply(_ update: LibraryUpdate) throws -> UpdateSummary {
        let result = update.applied(to: try load())
        try database.transaction { tx in
            var newIDs: [Int64: Int64] = [:]
            for var product in result.products {
                let temporaryID = product.id
                if temporaryID < 0 { product.id = 0 }
                let id = try save(product, in: tx)
                if temporaryID < 0 { newIDs[temporaryID] = id }
            }
            for var recipe in result.recipes {
                for index in recipe.ingredients.indices {
                    if let productID = recipe.ingredients[index].productID, productID < 0 {
                        recipe.ingredients[index].productID = newIDs[productID]
                    }
                }
                _ = try save(recipe, in: tx)
            }
        }
        return result.summary
    }

    /// Deletes a recipe, or archives it when past orders reference it.
    public func remove(recipeID: Int64) throws -> RemoveResult {
        try database.transaction { tx in
            let used = try tx.run("SELECT COUNT(*) FROM order_dishes WHERE recipe_id = ?", [recipeID]).first?.first.flatMap { $0 }.flatMap { Int($0) } ?? 0
            if used > 0 {
                try tx.run("UPDATE recipes SET archived = 1 WHERE id = ?", [recipeID])
                return .archived
            }
            try tx.run("DELETE FROM recipes WHERE id = ?", [recipeID])
            return .deleted
        }
    }

    // MARK: Orders

    /// Saves a confirmed order: dishes plus the shopping list snapshot; returns its id.
    @discardableResult
    public func createOrder(dishes: [PlannedDish], items: [ShoppingItem], date: Date = Date()) throws -> Int64 {
        try database.transaction { tx in
            try tx.run("INSERT INTO orders (created_at) VALUES (?)", [Self.string(date)])
            let id = tx.lastInsertID
            for dish in dishes {
                try tx.run("INSERT INTO order_dishes (order_id, recipe_id, times_per_week) VALUES (?, ?, ?)", [id, dish.recipeID, dish.times])
            }
            for item in items {
                try tx.run("""
                    INSERT INTO order_shopping_items (order_id, product_id, quantity_needed, package_count, quantity_to_buy,
                        unit_price_snapshot, line_total_snapshot, checked)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                    """, [id, item.productID, item.quantityNeeded, item.packageCount, item.quantityToBuy,
                          item.unitPriceSnapshot, item.lineTotalSnapshot, item.checked])
            }
            return id
        }
    }

    public func setChecked(itemID: Int64, _ checked: Bool) throws {
        try database.query("UPDATE order_shopping_items SET checked = ? WHERE id = ?", [checked, itemID])
    }

    public func setAllChecked(orderID: Int64, _ checked: Bool) throws {
        try database.query("UPDATE order_shopping_items SET checked = ? WHERE order_id = ?", [checked, orderID])
    }

    public func deleteOrder(id: Int64) throws {
        try database.query("DELETE FROM orders WHERE id = ?", [id])
    }

    // MARK: Analyses

    @discardableResult
    public func save(_ analysis: Analysis) throws -> Int64 {
        try database.transaction { tx in
            try tx.run("INSERT INTO analyses (created_at, order_ids, input_text, result_text, source, model) VALUES (?, ?, ?, ?, ?, ?)",
                       [Self.string(analysis.createdAt), analysis.orderIDs.map(String.init).joined(separator: ","),
                        analysis.inputText, analysis.resultText, analysis.source.rawValue, analysis.model])
            return tx.lastInsertID
        }
    }

    public func deleteAnalysis(id: Int64) throws {
        try database.query("DELETE FROM analyses WHERE id = ?", [id])
    }

    // MARK: Whole library

    /// Replaces everything with a backup, keeping its ids so that links stay valid.
    public func replaceAll(with library: Library) throws {
        try database.transaction { tx in
            for table in ["analyses", "order_shopping_items", "order_dishes", "orders", "recipe_ingredients", "recipes", "products"] {
                try tx.run("DELETE FROM \(table)")
            }
            try tx.run("DELETE FROM sqlite_sequence")
            for p in library.products {
                try tx.run("""
                    INSERT INTO products (id, name_cz, brand, measure_domain, package_size, avg_unit_weight_g, price_czk,
                        calories_per_100, protein_per_100, fat_per_100, carbs_per_100, category, aliases, tesco_url, archived, updated_at,
                        barcode, fiber_per_100, sugars_per_100, saturated_fat_per_100, salt_per_100)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """, [p.id, p.nameCZ, nonEmpty(p.brand), p.measureDomain.rawValue, max(p.packageSize, 0.001), p.avgUnitWeightG,
                          p.priceCZK, p.caloriesPer100, p.proteinPer100, p.fatPer100, p.carbsPer100, nonEmpty(p.category),
                          nonEmpty(p.aliases), nonEmpty(p.tescoURL), p.archived, Self.string(p.updatedAt), nonEmpty(p.barcode),
                          p.fiberPer100, p.sugarsPer100, p.saturatedFatPer100, p.saltPer100])
            }
            let productIDs = Set(library.products.map(\.id))
            for r in library.recipes {
                try tx.run("INSERT INTO recipes (id, title, instructions, tags, archived, created_at, servings) VALUES (?, ?, ?, ?, ?, ?, ?)",
                           [r.id, r.title, r.instructions, r.tags, r.archived, Self.string(r.createdAt), r.servings])
                for (index, item) in r.ingredients.enumerated() {
                    try tx.run("""
                        INSERT INTO recipe_ingredients (recipe_id, product_id, ingredient_name_raw, quantity, unit_note, position)
                        VALUES (?, ?, ?, ?, ?, ?)
                        """, [r.id, item.productID.flatMap { productIDs.contains($0) ? $0 : nil }, item.nameRaw, item.quantity,
                              nonEmpty(item.unitNote), index])
                }
            }
            let recipeIDs = Set(library.recipes.map(\.id))
            for o in library.orders {
                try tx.run("INSERT INTO orders (id, created_at) VALUES (?, ?)", [o.id, Self.string(o.createdAt)])
                for dish in o.dishes where recipeIDs.contains(dish.recipeID) {
                    try tx.run("INSERT OR REPLACE INTO order_dishes (order_id, recipe_id, times_per_week) VALUES (?, ?, ?)",
                               [o.id, dish.recipeID, max(dish.times, 1)])
                }
                for item in o.items where productIDs.contains(item.productID) {
                    try tx.run("""
                        INSERT INTO order_shopping_items (order_id, product_id, quantity_needed, package_count, quantity_to_buy,
                            unit_price_snapshot, line_total_snapshot, checked)
                        VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                        """, [o.id, item.productID, item.quantityNeeded, item.packageCount, item.quantityToBuy,
                              item.unitPriceSnapshot, item.lineTotalSnapshot, item.checked])
                }
            }
            for a in library.analyses {
                try tx.run("INSERT INTO analyses (id, created_at, order_ids, input_text, result_text, source, model) VALUES (?, ?, ?, ?, ?, ?, ?)",
                           [a.id, Self.string(a.createdAt), a.orderIDs.map(String.init).joined(separator: ","),
                            a.inputText, a.resultText, a.source.rawValue, a.model])
            }
        }
    }

    /// Adds the sample catalog and recipes (skips products that already exist).
    public func addSampleData() throws {
        _ = try importProducts(SampleData.products)
        let ids = Dictionary(try load().products.map { ($0.nameCZ, $0.id) }, uniquingKeysWith: { first, _ in first })
        let existingTitles = Set(try load().recipes.map(\.title))
        for recipe in SampleData.recipes(productIDs: ids) where !existingTitles.contains(recipe.title) {
            try save(recipe)
        }
    }

    // MARK: Helpers

    private static let formatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    static func string(_ date: Date) -> String { formatter.string(from: date) }

    func date(_ text: String?) -> Date {
        text.flatMap { Self.formatter.date(from: $0) ?? ISO8601DateFormatter().date(from: $0) } ?? Date()
    }

    func int(_ text: String?) -> Int64 { Int64(text ?? "") ?? 0 }
    func double(_ text: String?) -> Double? { text.flatMap(Double.init) }
    func nonEmpty(_ text: String?) -> String? {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }
}

/// Daily automatic backups (`Backups/nutriplan-YYYY-MM-DD.nutriplan`, the last 14 kept).
public struct BackupManager: Sendable {
    public static let keep = 14
    public let directory: URL

    public init(storageDirectory: URL) {
        directory = storageDirectory.appendingPathComponent("Backups", isDirectory: true)
    }

    public struct Item: Identifiable, Hashable, Sendable {
        public var url: URL
        public var date: Date
        public var size: Int
        public var id: URL { url }
    }

    public func list() -> [Item] {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys)) ?? []
        return files.filter { $0.pathExtension == Backup.fileExtension }.map { url in
            let values = try? url.resourceValues(forKeys: Set(keys))
            return Item(url: url, date: values?.contentModificationDate ?? .distantPast, size: values?.fileSize ?? 0)
        }.sorted { $0.date > $1.date }
    }

    public static func dayName(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return "nutriplan-\(formatter.string(from: date)).\(Backup.fileExtension)"
    }

    /// Writes today's automatic backup unless it exists (or always with `force`).
    @discardableResult
    public func writeDaily(_ library: Library, diary: [DiaryEntry] = [], userFoods: [UserFood] = [], date: Date = Date(), force: Bool = false) throws -> URL? {
        let url = directory.appendingPathComponent(Self.dayName(date))
        if !force, FileManager.default.fileExists(atPath: url.path) { return nil }
        return try write(library, diary: diary, userFoods: userFoods, to: url)
    }

    /// Writes a backup file with the given name (e.g. before replacing data on import).
    @discardableResult
    public func write(_ library: Library, diary: [DiaryEntry] = [], userFoods: [UserFood] = [], name: String) throws -> URL {
        try write(library, diary: diary, userFoods: userFoods, to: directory.appendingPathComponent(name))
    }

    private func write(_ library: Library, diary: [DiaryEntry], userFoods: [UserFood], to url: URL) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Backup(library: library, diary: diary, userFoods: userFoods).encoded().write(to: url, options: .atomic)
        prune()
        return url
    }

    public func delete(_ item: Item) {
        try? FileManager.default.removeItem(at: item.url)
    }

    private func prune() {
        for item in list().dropFirst(Self.keep) {
            delete(item)
        }
    }
}
