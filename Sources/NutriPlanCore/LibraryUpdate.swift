import Foundation

/// Name identity for recipe titles, ingredient names and aliases: case, diacritics and extra
/// spaces are ignored ("Курячі  стегна" = "курячі стегна", "Mléko" = "mleko").
public enum NameKey {
    public static func make(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }

    /// Comma-separated names united without duplicates; the order of first appearance is kept.
    public static func union(_ lists: String?...) -> String? {
        var seen = Set<String>()
        var result: [String] = []
        for list in lists {
            for name in (list ?? "").split(separator: ",") {
                let trimmed = name.trimmingCharacters(in: .whitespaces)
                guard !trimmed.isEmpty, seen.insert(make(trimmed)).inserted else { continue }
                result.append(trimmed)
            }
        }
        return result.isEmpty ? nil : result.joined(separator: ", ")
    }
}

/// Additive update file (`.nutriplan`, JSON, `"format": "nutriplan-update"`): recipes and products
/// that Claude prepares from the user's recipes and photos of Tesco orders (docs/DATA_MODEL.md).
/// Unlike a backup it never replaces or removes anything: products merge by name and brand,
/// recipes by title, and only the fields given in the file change.
public struct LibraryUpdate: Codable, Sendable {
    public static let formatName = "nutriplan-update"
    public static let currentVersion = 1

    public var format: String
    public var version: Int
    /// Free text for people, e.g. "Tesco order of 5 Dec 2026".
    public var note: String?
    public var products: [ProductEntry]
    public var recipes: [RecipeEntry]

    public init(note: String? = nil, products: [ProductEntry] = [], recipes: [RecipeEntry] = []) {
        format = Self.formatName
        version = Self.currentVersion
        self.note = note
        self.products = products
        self.recipes = recipes
    }

    enum CodingKeys: String, CodingKey {
        case format, version, note, products, recipes
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        format = try c.decode(String.self, forKey: .format)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        note = try c.decodeIfPresent(String.self, forKey: .note)
        products = try c.decodeIfPresent([ProductEntry].self, forKey: .products) ?? []
        recipes = try c.decodeIfPresent([RecipeEntry].self, forKey: .recipes) ?? []
    }

    /// A product as Claude read it from an order or a label. Absent fields stay as they are.
    public struct ProductEntry: Codable, Hashable, Sendable {
        public var nameCZ: String
        public var brand: String?
        public var measureDomain: MeasureDomain?
        /// One package in the base unit: grams for `weight`, pieces for `count`.
        public var packageSize: Double?
        public var avgUnitWeightG: Double?
        /// Price of one package as paid, CZK.
        public var priceCZK: Double?
        public var caloriesPer100: Double?
        public var proteinPer100: Double?
        public var fatPer100: Double?
        public var carbsPer100: Double?
        public var category: String?
        /// Added to the product's aliases, never replacing them.
        public var aliases: String?
        public var tescoURL: String?
        public var barcode: String?
        public var fiberPer100: Double?
        public var sugarsPer100: Double?
        public var saturatedFatPer100: Double?
        public var saltPer100: Double?

        public init(nameCZ: String, brand: String? = nil, measureDomain: MeasureDomain? = nil, packageSize: Double? = nil,
                    avgUnitWeightG: Double? = nil, priceCZK: Double? = nil, caloriesPer100: Double? = nil,
                    proteinPer100: Double? = nil, fatPer100: Double? = nil, carbsPer100: Double? = nil,
                    category: String? = nil, aliases: String? = nil, tescoURL: String? = nil, barcode: String? = nil,
                    fiberPer100: Double? = nil, sugarsPer100: Double? = nil, saturatedFatPer100: Double? = nil,
                    saltPer100: Double? = nil) {
            self.nameCZ = nameCZ
            self.brand = brand
            self.measureDomain = measureDomain
            self.packageSize = packageSize
            self.avgUnitWeightG = avgUnitWeightG
            self.priceCZK = priceCZK
            self.caloriesPer100 = caloriesPer100
            self.proteinPer100 = proteinPer100
            self.fatPer100 = fatPer100
            self.carbsPer100 = carbsPer100
            self.category = category
            self.aliases = aliases
            self.tescoURL = tescoURL
            self.barcode = barcode
            self.fiberPer100 = fiberPer100
            self.sugarsPer100 = sugarsPer100
            self.saturatedFatPer100 = saturatedFatPer100
            self.saltPer100 = saltPer100
        }

        enum CodingKeys: String, CodingKey {
            case brand, category, aliases, barcode
            case nameCZ = "name_cz"
            case measureDomain = "measure_domain"
            case packageSize = "package_size"
            case avgUnitWeightG = "avg_unit_weight_g"
            case priceCZK = "price_czk"
            case caloriesPer100 = "calories_per_100"
            case proteinPer100 = "protein_per_100"
            case fatPer100 = "fat_per_100"
            case carbsPer100 = "carbs_per_100"
            case tescoURL = "tesco_url"
            case fiberPer100 = "fiber_per_100"
            case sugarsPer100 = "sugars_per_100"
            case saturatedFatPer100 = "saturated_fat_per_100"
            case saltPer100 = "salt_per_100"
        }
    }

    /// Points an ingredient at a product of the same file or of the app, by name and brand.
    public struct ProductRef: Codable, Hashable, Sendable {
        public var nameCZ: String
        public var brand: String?

        public init(nameCZ: String, brand: String? = nil) {
            self.nameCZ = nameCZ
            self.brand = brand
        }

        enum CodingKeys: String, CodingKey {
            case brand
            case nameCZ = "name_cz"
        }
    }

    public struct IngredientEntry: Codable, Hashable, Sendable {
        /// Name in the recipe's language; matches an existing ingredient of the recipe.
        public var name: String
        /// In the base unit of the product (g / pcs); approximate without a product.
        public var quantity: Double?
        public var unitNote: String?
        public var product: ProductRef?

        public init(name: String, quantity: Double? = nil, unitNote: String? = nil, product: ProductRef? = nil) {
            self.name = name
            self.quantity = quantity
            self.unitNote = unitNote
            self.product = product
        }

        enum CodingKeys: String, CodingKey {
            case name, quantity, product
            case unitNote = "unit_note"
        }
    }

    public struct RecipeEntry: Codable, Hashable, Sendable {
        public var title: String
        public var instructions: String?
        public var tags: String?
        /// Portions one cooking gives (food diary).
        public var servings: Double?
        public var ingredients: [IngredientEntry]

        public init(title: String, instructions: String? = nil, tags: String? = nil, servings: Double? = nil, ingredients: [IngredientEntry] = []) {
            self.title = title
            self.instructions = instructions
            self.tags = tags
            self.servings = servings
            self.ingredients = ingredients
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            title = try c.decode(String.self, forKey: .title)
            instructions = try c.decodeIfPresent(String.self, forKey: .instructions)
            tags = try c.decodeIfPresent(String.self, forKey: .tags)
            servings = try c.decodeIfPresent(Double.self, forKey: .servings)
            ingredients = try c.decodeIfPresent([IngredientEntry].self, forKey: .ingredients) ?? []
        }
    }

    public enum UpdateError: Error, Equatable {
        case notAnUpdate
        case newerVersion(Int)
    }

    public static func decode(_ data: Data) throws -> LibraryUpdate {
        let update: LibraryUpdate
        do {
            update = try JSONDecoder().decode(LibraryUpdate.self, from: data)
        } catch {
            throw UpdateError.notAnUpdate
        }
        guard update.format == formatName else { throw UpdateError.notAnUpdate }
        guard update.version <= currentVersion else { throw UpdateError.newerVersion(update.version) }
        return update
    }

    /// Whether an opened file is an update; any other `.nutriplan` file is treated as a backup.
    public static func isUpdate(_ data: Data) -> Bool {
        struct Probe: Decodable { var format: String? }
        return (try? JSONDecoder().decode(Probe.self, from: data))?.format == formatName
    }

    public static func productKey(_ name: String, _ brand: String?) -> String {
        NameKey.make(name) + "|" + NameKey.make(brand ?? "")
    }

    /// What the update does to a library, computed without writing: products and recipes to save
    /// (new products carry temporary negative ids, new recipes id 0) and a summary for the user.
    public struct Result: Sendable {
        public var products: [Product]
        public var recipes: [Recipe]
        public var summary: UpdateSummary
    }

    public func applied(to library: Library) -> Result {
        var summary = UpdateSummary()
        var products = library.productsByID
        var byKey: [String: Int64] = [:]
        for product in library.products {
            let key = Self.productKey(product.nameCZ, product.brand)
            // An active product wins over an archived one with the same name.
            if let current = byKey[key], products[current]?.archived == false { continue }
            byKey[key] = product.id
        }
        var changed: [Int64] = []
        func touch(_ id: Int64) { if !changed.contains(id) { changed.append(id) } }
        var nextNewID: Int64 = -1

        for entry in self.products {
            guard !NameKey.make(entry.nameCZ).isEmpty else { summary.productsSkipped += 1; continue }
            let key = Self.productKey(entry.nameCZ, entry.brand)
            if let id = byKey[key], let current = products[id] {
                let merged = entry.merged(into: current)
                if merged != current {
                    products[id] = merged
                    touch(id)
                }
            } else if var created = entry.makeProduct() {
                created.id = nextNewID
                nextNewID -= 1
                products[created.id] = created
                byKey[key] = created.id
                touch(created.id)
            } else {
                summary.productsSkipped += 1
            }
        }

        func resolve(_ ref: ProductRef) -> Int64? {
            if let id = byKey[Self.productKey(ref.nameCZ, ref.brand)] { return id }
            // Without a brand, a single product with that name is unambiguous.
            guard (ref.brand ?? "").isEmpty else { return nil }
            let name = NameKey.make(ref.nameCZ)
            let matches = products.values.filter { !$0.archived && NameKey.make($0.nameCZ) == name }
            return matches.count == 1 ? matches[0].id : nil
        }

        var recipesByTitle: [String: Recipe] = [:]
        for recipe in library.recipes where !recipe.archived && recipesByTitle[NameKey.make(recipe.title)] == nil {
            recipesByTitle[NameKey.make(recipe.title)] = recipe
        }
        var changedRecipes: [String: Recipe] = [:]
        var recipeOrder: [String] = []
        for entry in recipes {
            let titleKey = NameKey.make(entry.title)
            guard !titleKey.isEmpty else { continue }
            let base = changedRecipes[titleKey] ?? recipesByTitle[titleKey]
            let outcome = entry.merged(into: base, resolve: resolve)
            summary.ingredientsLinked += outcome.linked
            summary.unresolved += outcome.unresolved
            // The recipe's name for a product becomes its alias: on-device matching learns it.
            for (productID, name) in outcome.links {
                guard var product = products[productID], NameKey.make(product.nameCZ) != NameKey.make(name) else { continue }
                let aliases = NameKey.union(product.aliases, name)
                if aliases != product.aliases {
                    product.aliases = aliases
                    products[productID] = product
                    touch(productID)
                }
            }
            if outcome.recipe != base {
                changedRecipes[titleKey] = outcome.recipe
                if !recipeOrder.contains(titleKey) { recipeOrder.append(titleKey) }
            }
        }

        let savedProducts = changed.compactMap { products[$0] }
        summary.productsAdded = savedProducts.filter { $0.id < 0 }.count
        summary.productsUpdated = savedProducts.count - summary.productsAdded
        let savedRecipes = recipeOrder.compactMap { changedRecipes[$0] }
        summary.recipesAdded = savedRecipes.filter { $0.id == 0 }.count
        summary.recipesUpdated = savedRecipes.count - summary.recipesAdded
        return Result(products: savedProducts, recipes: savedRecipes, summary: summary)
    }
}

extension LibraryUpdate.ProductEntry {
    /// The existing product with every field the entry gives; aliases are united, an archived
    /// product comes back.
    public func merged(into product: Product) -> Product {
        var p = product
        if let measureDomain { p.measureDomain = measureDomain }
        if let packageSize, packageSize > 0 { p.packageSize = packageSize }
        if let avgUnitWeightG, avgUnitWeightG > 0 { p.avgUnitWeightG = avgUnitWeightG }
        if let priceCZK, priceCZK >= 0 { p.priceCZK = priceCZK }
        if let caloriesPer100 { p.caloriesPer100 = caloriesPer100 }
        if let proteinPer100 { p.proteinPer100 = proteinPer100 }
        if let fatPer100 { p.fatPer100 = fatPer100 }
        if let carbsPer100 { p.carbsPer100 = carbsPer100 }
        if let category = category?.trimmingCharacters(in: .whitespaces), !category.isEmpty { p.category = category }
        if let tescoURL = tescoURL?.trimmingCharacters(in: .whitespaces), !tescoURL.isEmpty { p.tescoURL = tescoURL }
        if let barcode = barcode?.filter(\.isNumber), !barcode.isEmpty { p.barcode = barcode }
        if let fiberPer100 { p.fiberPer100 = fiberPer100 }
        if let sugarsPer100 { p.sugarsPer100 = sugarsPer100 }
        if let saturatedFatPer100 { p.saturatedFatPer100 = saturatedFatPer100 }
        if let saltPer100 { p.saltPer100 = saltPer100 }
        p.aliases = NameKey.union(p.aliases, aliases)
        p.archived = false
        return p
    }

    /// A new product, or nil without a package size (shopping needs whole packages).
    public func makeProduct() -> Product? {
        guard let packageSize, packageSize > 0 else { return nil }
        let brand = brand?.trimmingCharacters(in: .whitespaces)
        return merged(into: Product(nameCZ: nameCZ.trimmingCharacters(in: .whitespaces),
                                    brand: brand?.isEmpty == false ? brand : nil,
                                    measureDomain: measureDomain ?? .weight, packageSize: packageSize))
    }
}

extension LibraryUpdate.RecipeEntry {
    struct Outcome {
        var recipe: Recipe
        var linked = 0
        var unresolved = 0
        /// Product id and the recipe's name for it.
        var links: [(Int64, String)] = []
    }

    /// A new recipe from the entry, or the existing one with the entry merged in: an ingredient
    /// with the same name gets the entry's product, quantity and unit; other entries are
    /// appended. Nothing is removed, and text fields are filled only when empty.
    func merged(into existing: Recipe?, resolve: (LibraryUpdate.ProductRef) -> Int64?) -> Outcome {
        var recipe = existing ?? Recipe(title: title.trimmingCharacters(in: .whitespacesAndNewlines))
        if let instructions = instructions?.trimmingCharacters(in: .whitespacesAndNewlines), !instructions.isEmpty,
           recipe.instructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            recipe.instructions = instructions
        }
        if let tags = tags?.trimmingCharacters(in: .whitespaces), !tags.isEmpty, recipe.tags.trimmingCharacters(in: .whitespaces).isEmpty {
            recipe.tags = tags
        }
        if let servings, servings > 0 { recipe.servings = servings }
        var outcome = Outcome(recipe: recipe)
        for item in ingredients {
            let name = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { continue }
            var productID: Int64?
            if let ref = item.product {
                productID = resolve(ref)
                if productID == nil { outcome.unresolved += 1 }
            }
            let unitNote = item.unitNote?.trimmingCharacters(in: .whitespaces)
            let key = NameKey.make(name)
            if let index = recipe.ingredients.firstIndex(where: { NameKey.make($0.nameRaw) == key }) {
                if let productID, recipe.ingredients[index].productID != productID {
                    recipe.ingredients[index].productID = productID
                    outcome.linked += 1
                }
                if let quantity = item.quantity, quantity >= 0 { recipe.ingredients[index].quantity = quantity }
                if let unitNote { recipe.ingredients[index].unitNote = unitNote.isEmpty ? nil : unitNote }
            } else {
                recipe.ingredients.append(RecipeIngredient(recipeID: recipe.id, productID: productID, nameRaw: name,
                                                           quantity: max(0, item.quantity ?? 0),
                                                           unitNote: unitNote?.isEmpty == false ? unitNote : nil,
                                                           position: recipe.ingredients.count))
                if productID != nil { outcome.linked += 1 }
            }
            if let productID { outcome.links.append((productID, name)) }
        }
        outcome.recipe = recipe
        return outcome
    }
}

/// What an update file changes, shown before and after applying it.
public struct UpdateSummary: Equatable, Sendable {
    public var productsAdded = 0
    public var productsUpdated = 0
    /// New products without a package size, or without a name.
    public var productsSkipped = 0
    public var recipesAdded = 0
    public var recipesUpdated = 0
    public var ingredientsLinked = 0
    /// Ingredients pointing at a product that is neither in the file nor in the app.
    public var unresolved = 0

    public init() {}

    public var hasChanges: Bool { productsAdded + productsUpdated + recipesAdded + recipesUpdated > 0 }

    public var text: String {
        [(productsAdded, "nutriplan.update.productsAdded"), (productsUpdated, "nutriplan.update.productsUpdated"),
         (recipesAdded, "nutriplan.update.recipesAdded"), (recipesUpdated, "nutriplan.update.recipesUpdated"),
         (ingredientsLinked, "nutriplan.update.linked"), (unresolved, "nutriplan.update.unresolved"),
         (productsSkipped, "nutriplan.update.skipped")]
            .filter { $0.0 > 0 }
            .map { L($0.1, $0.0) }
            .joined(separator: "\n")
    }
}
