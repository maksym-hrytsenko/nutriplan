import SwiftUI
import NutriPlanCore

extension Color {
    /// Fresh green of the icon; readable in light and dark themes.
    static let nutriAccent = Color(red: 0.13, green: 0.62, blue: 0.43)
    static let nutriWarning = Color.orange
}

/// Back to the hub and Settings on every tab's root screen.
struct RootToolbar: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(\.showsHubButton) private var showsHubButton

    func body(content: Content) -> some View {
        content.toolbar {
            if showsHubButton {
                ToolbarItem(placement: .topBarLeading) {
                    Button { model.context.exitToHub() } label: {
                        Image(systemName: "square.grid.2x2")
                    }
                    .accessibilityLabel(L("nutriplan.hub.back"))
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { model.showSettings = true } label: { Image(systemName: "gearshape") }
                    .accessibilityLabel(L("nutriplan.settings.title"))
            }
        }
    }
}

extension View {
    func rootToolbar() -> some View { modifier(RootToolbar()) }
}

private struct ShowsHubButtonKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    var showsHubButton: Bool {
        get { self[ShowsHubButtonKey.self] }
        set { self[ShowsHubButtonKey.self] = newValue }
    }
}

/// Empty list placeholder with an optional action.
struct EmptyState: View {
    var symbol: String
    var title: String
    var message: String
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: symbol)
        } description: {
            Text(message)
        } actions: {
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
        }
    }
}

/// Horizontal filter chips.
struct ChipBar<Item: Hashable>: View {
    var items: [Item]
    @Binding var selection: Item?
    var title: (Item) -> String

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(items, id: \.self) { item in
                    let selected = selection == item
                    Button { selection = selected ? nil : item } label: {
                        Text(title(item))
                            .font(.caption.weight(.medium))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(selected ? Color.nutriAccent : Color(.tertiarySystemFill), in: Capsule())
                            .foregroundStyle(selected ? Color.white : Color.primary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 4)
        }
    }
}

/// Short message at the bottom that disappears by itself.
struct ToastModifier: ViewModifier {
    @Binding var message: String?

    func body(content: Content) -> some View {
        content.overlay(alignment: .bottom) {
            if let message {
                Text(message)
                    .font(.subheadline.weight(.medium))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.bottom, 70)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .task(id: message) {
                        try? await Task.sleep(for: .seconds(2.2))
                        withAnimation { self.message = nil }
                    }
            }
        }
        .animation(.spring(duration: 0.3), value: message)
    }
}

extension View {
    func toast(_ message: Binding<String?>) -> some View { modifier(ToastModifier(message: message)) }
}

/// Label + value row for detail cards.
struct InfoRow: View {
    var title: String
    var value: String
    var dimmed = false

    var body: some View {
        HStack {
            Text(title).foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .foregroundStyle(dimmed ? .secondary : .primary)
                .multilineTextAlignment(.trailing)
        }
        .font(.subheadline)
    }
}

/// "Разом ≈ X Kč", note about unknown prices, per day.
struct TotalsView: View {
    var totals: ShoppingTotals

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline) {
                Text(L("nutriplan.order.total", Format.approxPrice(totals.total)))
                    .font(.headline.monospacedDigit())
                Spacer()
                Text(L("nutriplan.order.perDay", Format.approxPrice(totals.perDay)))
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            if totals.isPartial {
                Label(L("nutriplan.order.partialPrices", totals.knownPriceCount, totals.lineCount), systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(Color.nutriWarning)
            }
        }
    }
}

/// Stepper-like − ×N + control used in the plan.
struct TimesControl: View {
    var times: Int
    var onChange: (Int) -> Void

    var body: some View {
        HStack(spacing: 2) {
            Button { onChange(times - 1) } label: { Image(systemName: "minus") }
                .disabled(times <= 1)
            Text("×\(times)")
                .font(.subheadline.monospacedDigit().weight(.semibold))
                .frame(minWidth: 30)
            Button { onChange(times + 1) } label: { Image(systemName: "plus") }
                .disabled(times >= timesRange.upperBound)
        }
        .buttonStyle(.bordered)
        .controlSize(.mini)
    }
}
