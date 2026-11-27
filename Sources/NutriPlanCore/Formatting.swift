import Foundation

/// Display formats shared by the screens and the shared shopping list text.
public enum Format {
    public static func number(_ value: Double, maxFractionDigits: Int = 1) -> String {
        let formatter = NumberFormatter()
        formatter.locale = Localization.locale
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = maxFractionDigits
        formatter.minimumFractionDigits = 0
        return formatter.string(from: NSNumber(value: value)) ?? String(value)
    }

    /// "300 г", "1,5 кг", "10 шт" (grams switch to kilograms from 1000).
    public static func quantity(_ value: Double, _ domain: MeasureDomain) -> String {
        switch domain {
        case .count: L("nutriplan.unit.pcsValue", number(value))
        case .weight where value >= 1000: L("nutriplan.unit.kgValue", number(value / 1000, maxFractionDigits: 2))
        case .weight: L("nutriplan.unit.gValue", number(value))
        }
    }

    /// Unit label of a domain for input fields: "г" / "шт".
    public static func unit(_ domain: MeasureDomain) -> String {
        domain == .count ? L("nutriplan.unit.pcs") : L("nutriplan.unit.g")
    }

    /// "109 Kč" or "ціна невідома".
    public static func price(_ value: Double?) -> String {
        guard let value else { return L("nutriplan.price.unknown") }
        return L("nutriplan.price.value", number(value, maxFractionDigits: value < 100 ? 1 : 0))
    }

    /// "≈ 1 234 Kč".
    public static func approxPrice(_ value: Double) -> String {
        L("nutriplan.price.approx", number(value, maxFractionDigits: 0))
    }

    /// "2 × 500 г" for a shopping line.
    public static func packages(_ count: Int, size: Double, _ domain: MeasureDomain) -> String {
        "\(count) × \(quantity(size, domain))"
    }

    public static func date(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Localization.locale
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }

    public static func shortDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Localization.locale
        formatter.setLocalizedDateFormatFromTemplate("dMMM")
        return formatter.string(from: date)
    }

    /// "18.09" as in the analysis sample description (BOT_SPEC §6).
    public static func dayMonth(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "uk")
        formatter.dateFormat = "dd.MM"
        return formatter.string(from: date)
    }

    /// Parses user input with either decimal separator ("1,5" or "1.5"); empty → nil.
    public static func parseDecimal(_ text: String) -> Double? {
        let cleaned = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard !cleaned.isEmpty, let value = Double(cleaned), value.isFinite else { return nil }
        return value
    }

    /// Value for an input field: "1.5" → "1,5" in uk/ru, nil → "".
    public static func editable(_ value: Double?) -> String {
        guard let value else { return "" }
        let formatter = NumberFormatter()
        formatter.locale = Localization.locale
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = false
        formatter.maximumFractionDigits = 3
        return formatter.string(from: NSNumber(value: value)) ?? String(value)
    }
}
