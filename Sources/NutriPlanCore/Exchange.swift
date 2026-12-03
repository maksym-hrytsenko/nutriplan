import Foundation

/// Product catalog as CSV: the bot's `import_products` format (columns of BOT_SPEC §3.1) plus
/// the optional app columns `aliases` and `tesco_url`.
public enum ProductCSV {
    public static let columns = [
        "name_cz", "brand", "measure_domain", "package_size", "avg_unit_weight_g", "price_czk",
        "calories_per_100", "protein_per_100", "fat_per_100", "carbs_per_100", "category", "aliases", "tesco_url",
        "barcode", "fiber_per_100", "sugars_per_100", "saturated_fat_per_100", "salt_per_100",
    ]

    public struct LineError: Hashable, Sendable {
        public var line: Int
        public var message: String
    }

    public struct Result: Sendable {
        public var products: [Product]
        public var errors: [LineError]
    }

    /// Parses a CSV with a header row. Rows with a missing name, an unknown domain or a
    /// package size that is not a positive number are reported and skipped.
    public static func parse(_ text: String) -> Result {
        let rows = CSV.rows(text)
        guard let header = rows.first?.map({ $0.trimmingCharacters(in: .whitespaces).lowercased() }) else {
            return Result(products: [], errors: [])
        }
        func column(_ name: String, _ row: [String]) -> String? {
            guard let index = header.firstIndex(of: name), index < row.count else { return nil }
            let value = row[index].trimmingCharacters(in: .whitespaces)
            return value.isEmpty ? nil : value
        }
        var products: [Product] = []
        var errors: [LineError] = []
        for (offset, row) in rows.dropFirst().enumerated() {
            let line = offset + 2
            if row.allSatisfy({ $0.trimmingCharacters(in: .whitespaces).isEmpty }) { continue }
            guard let name = column("name_cz", row) else {
                errors.append(LineError(line: line, message: "name_cz")); continue
            }
            guard let domain = MeasureDomain(rawValue: (column("measure_domain", row) ?? "weight").lowercased()) else {
                errors.append(LineError(line: line, message: "measure_domain")); continue
            }
            guard let size = column("package_size", row).flatMap(Format.parseDecimal), size > 0 else {
                errors.append(LineError(line: line, message: "package_size")); continue
            }
            let number = { (key: String) in column(key, row).flatMap(Format.parseDecimal) }
            products.append(Product(
                nameCZ: name, brand: column("brand", row), measureDomain: domain, packageSize: size,
                avgUnitWeightG: domain == .count ? number("avg_unit_weight_g") : nil,
                priceCZK: number("price_czk"), caloriesPer100: number("calories_per_100"),
                proteinPer100: number("protein_per_100"), fatPer100: number("fat_per_100"),
                carbsPer100: number("carbs_per_100"), category: column("category", row),
                aliases: column("aliases", row), tescoURL: column("tesco_url", row),
                barcode: column("barcode", row), fiberPer100: number("fiber_per_100"), sugarsPer100: number("sugars_per_100"),
                saturatedFatPer100: number("saturated_fat_per_100"), saltPer100: number("salt_per_100")))
        }
        return Result(products: products, errors: errors)
    }

    public static func export(_ products: [Product]) -> String {
        func value(_ number: Double?) -> String {
            guard let number else { return "" }
            return number == number.rounded() ? String(Int(number)) : String(number)
        }
        var lines = [columns.joined(separator: ",")]
        for p in products where !p.archived {
            let fields = [
                p.nameCZ, p.brand ?? "", p.measureDomain.rawValue, value(p.packageSize), value(p.avgUnitWeightG),
                value(p.priceCZK), value(p.caloriesPer100), value(p.proteinPer100), value(p.fatPer100),
                value(p.carbsPer100), p.category ?? "", p.aliases ?? "", p.tescoURL ?? "",
                p.barcode ?? "", value(p.fiberPer100), value(p.sugarsPer100), value(p.saturatedFatPer100), value(p.saltPer100),
            ]
            lines.append(fields.map(CSV.escape).joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Identity of a product for re-imports: the same name and brand update the product
    /// instead of adding a duplicate (the bot script always appended).
    public static func key(_ product: Product) -> String {
        "\(product.nameCZ.lowercased())|\((product.brand ?? "").lowercased())"
    }
}

/// Minimal RFC 4180 reader/writer: quoted fields, doubled quotes, commas and newlines inside quotes.
enum CSV {
    static func rows(_ text: String) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var quoted = false
        var iterator = text.replacingOccurrences(of: "\r\n", with: "\n").makeIterator()
        var pending: Character?
        while let char = pending ?? iterator.next() {
            pending = nil
            if quoted {
                if char == "\"" {
                    if let next = iterator.next() {
                        if next == "\"" { field.append("\"") } else { quoted = false; pending = next }
                    } else {
                        quoted = false
                    }
                } else {
                    field.append(char)
                }
            } else {
                switch char {
                case "\"" where field.isEmpty: quoted = true
                case ",": row.append(field); field = ""
                case "\n": row.append(field); rows.append(row); row = []; field = ""
                default: field.append(char)
                }
            }
        }
        if !field.isEmpty || !row.isEmpty {
            row.append(field)
            rows.append(row)
        }
        return rows
    }

    static func escape(_ value: String) -> String {
        guard value.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" }) else { return value }
        return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}

/// Full backup file (`.nutriplan`, JSON): the whole library with its ids.
public struct Backup: Codable, Sendable {
    public static let currentVersion = 1
    public static let fileExtension = "nutriplan"

    public var format: String
    public var version: Int
    public var exportedAt: Date
    public var library: Library
    /// Food diary records (photos stay on the device). nil in files made before the diary:
    /// restoring such a file keeps the current diary.
    public var diary: [DiaryEntry]?
    /// The user's own foods. nil in older files: restoring such a file keeps the current ones.
    public var userFoods: [UserFood]?

    public init(library: Library, diary: [DiaryEntry]? = nil, userFoods: [UserFood]? = nil, exportedAt: Date = Date()) {
        format = "nutriplan-backup"
        version = Self.currentVersion
        self.exportedAt = exportedAt
        self.library = library
        self.diary = diary
        self.userFoods = userFoods
    }

    enum CodingKeys: String, CodingKey {
        case format, version, library, diary
        case userFoods = "user_foods"
        case exportedAt = "exported_at"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        format = try c.decode(String.self, forKey: .format)
        version = try c.decode(Int.self, forKey: .version)
        exportedAt = try c.decodeIfPresent(Date.self, forKey: .exportedAt) ?? Date()
        library = try c.decode(Library.self, forKey: .library)
        diary = try c.decodeIfPresent([DiaryEntry].self, forKey: .diary)
        userFoods = try c.decodeIfPresent([UserFood].self, forKey: .userFoods)
    }

    public enum BackupError: Error, Equatable {
        case notABackup
        case newerVersion(Int)
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(self)
    }

    public static func decode(_ data: Data) throws -> Backup {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let backup: Backup
        do {
            backup = try decoder.decode(Backup.self, from: data)
        } catch {
            throw BackupError.notABackup
        }
        guard backup.format == "nutriplan-backup" else { throw BackupError.notABackup }
        guard backup.version <= currentVersion else { throw BackupError.newerVersion(backup.version) }
        return backup
    }
}

/// Plain text of a shopping list for sharing (messages, notes, a Tesco order by hand).
public enum ShoppingListText {
    /// `unlinked`: ingredients without a product, listed by name after the products.
    public static func make(order: Order, products: [Int64: Product], unlinked: [UnlinkedNeed] = [], includeChecked: Bool = true) -> String {
        var lines = [L("nutriplan.share.title", Format.shortDate(order.createdAt))]
        for item in order.items where includeChecked || !item.checked {
            guard let product = products[item.productID] else { continue }
            let mark = item.checked ? "✓" : "•"
            var line = "\(mark) \(product.displayName) — \(Format.packages(item.packageCount, size: product.packageSize, product.measureDomain))"
            if let total = item.lineTotalSnapshot { line += ", \(Format.price(total))" }
            lines.append(line)
        }
        if !unlinked.isEmpty {
            lines.append("")
            lines.append(L("nutriplan.share.unlinked"))
            for need in unlinked {
                let amount = need.amountText
                lines.append("? \(need.name)" + (amount.isEmpty ? "" : " — \(amount)"))
            }
        }
        let totals = order.totals
        lines.append("")
        lines.append(L("nutriplan.order.total", Format.approxPrice(totals.total)))
        return lines.joined(separator: "\n")
    }
}
