import SwiftUI
import NutriPlanCore

/// "📜 Історія": past orders, newest first (BOT_SPEC §4.5).
struct HistoryView: View {
    @Environment(AppModel.self) private var model
    @State private var deleting: Order?

    var body: some View {
        List {
            ForEach(model.library.orders) { order in
                NavigationLink(value: Route.order(order.id)) { OrderRow(order: order) }
                    .swipeActions {
                        Button(L("nutriplan.common.delete"), role: .destructive) { deleting = order }
                    }
            }
        }
        .listStyle(.plain)
        .navigationTitle(L("nutriplan.tab.history"))
        .navigationBarTitleDisplayMode(.inline)
        .overlay {
            if model.library.orders.isEmpty {
                EmptyState(symbol: "clock.arrow.circlepath", title: L("nutriplan.history.empty"), message: L("nutriplan.history.emptyMessage"),
                           actionTitle: L("nutriplan.history.create")) { model.tab = .plan }
            }
        }
        .confirmationDialog(L("nutriplan.order.deleteTitle"), isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible) {
            Button(L("nutriplan.order.delete"), role: .destructive) {
                if let order = deleting { model.write { try $0.deleteOrder(id: order.id) } }
            }
            Button(L("nutriplan.common.no"), role: .cancel) {}
        }
    }
}

/// "дата — Страва×N, Страва×N" with the total.
struct OrderRow: View {
    @Environment(AppModel.self) private var model
    var order: Order
    var showsProgress = true

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(Format.date(order.createdAt)).font(.subheadline.weight(.medium))
                Spacer()
                Text(Format.approxPrice(order.totals.total)).font(.subheadline.monospacedDigit())
            }
            Text(summary).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            if showsProgress, !order.items.isEmpty {
                Text(order.isShoppingDone ? L("nutriplan.order.done") : L("nutriplan.order.bought", order.checkedCount, order.items.count))
                    .font(.caption2)
                    .foregroundStyle(order.isShoppingDone ? Color.nutriAccent : .secondary)
            }
        }
    }

    private var summary: String {
        let dishes = order.dishes.map { dish in "\(model.library.recipe(dish.recipeID)?.title ?? "—") ×\(dish.times)" }
        return dishes.isEmpty ? L("nutriplan.history.noDishes") : dishes.joined(separator: ", ")
    }
}

/// "📊 Аналіз": orders with checkboxes, "Обрано: N", the button active from one order
/// (BOT_SPEC §4.6, §7.6), and the saved ratings.
struct AnalysisView: View {
    @Environment(AppModel.self) private var model
    @State private var selected: Set<Int64> = []

    var body: some View {
        List {
            if !model.library.orders.isEmpty {
                Section {
                    ForEach(model.library.orders) { order in
                        HStack(spacing: 10) {
                            Image(systemName: selected.contains(order.id) ? "checkmark.square.fill" : "square")
                                .font(.title3)
                                .foregroundStyle(selected.contains(order.id) ? Color.nutriAccent : Color.secondary)
                            OrderRow(order: order, showsProgress: false)
                        }
                        .contentShape(Rectangle())
                        .onTapGesture {
                            if selected.contains(order.id) { selected.remove(order.id) } else { selected.insert(order.id) }
                        }
                    }
                } header: {
                    HStack {
                        Text(L("nutriplan.analysis.selected", selected.count))
                        Spacer()
                        if !selected.isEmpty {
                            Button(L("nutriplan.analysis.reset")) { selected = [] }.font(.caption)
                        }
                    }
                } footer: {
                    Text(L("nutriplan.analysis.footer"))
                }
            }
            if !model.library.analyses.isEmpty {
                Section(L("nutriplan.analysis.saved")) {
                    ForEach(model.library.analyses) { analysis in
                        NavigationLink(value: Route.analysis(analysis.id)) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(analysis.verdict ?? analysis.headline).font(.subheadline).lineLimit(1)
                                Text(Format.date(analysis.createdAt) + " · " + analysis.headline)
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                        .swipeActions {
                            Button(L("nutriplan.common.delete"), role: .destructive) {
                                model.write { try $0.deleteAnalysis(id: analysis.id) }
                            }
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .environment(\.defaultMinListRowHeight, 36)
        .navigationTitle(L("nutriplan.tab.analysis"))
        .navigationBarTitleDisplayMode(.inline)
        .overlay {
            if model.library.orders.isEmpty && model.library.analyses.isEmpty {
                EmptyState(symbol: "chart.pie", title: L("nutriplan.history.empty"), message: L("nutriplan.analysis.emptyMessage"),
                           actionTitle: L("nutriplan.history.create")) { model.tab = .plan }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if !model.library.orders.isEmpty {
                Button {
                    model.startAnalysis(orderIDs: model.library.orders.filter { selected.contains($0.id) }.map(\.id))
                } label: {
                    Label(L("nutriplan.analysis.run", selected.count), systemImage: "sparkles")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(selected.isEmpty)
                .padding(.horizontal, 16)
                .padding(.bottom, 6)
            }
        }
        .onChange(of: model.library.orders.map(\.id)) { _, ids in selected.formIntersection(ids) }
    }
}

/// A rating in progress: the answer, an error with "try again", or the manual way.
struct AnalysisRunView: View {
    @Environment(AppModel.self) private var model
    var runID: UUID
    @State private var pasted = ""
    @State private var copied = false

    var body: some View {
        if let run = model.run(runID) {
            switch run.state {
            case .done(let id):
                AnalysisResultView(analysisID: id)
            case .loading:
                List {
                    Section {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text(L("nutriplan.analysis.progress")).font(.subheadline)
                        }
                    }
                    NutritionSection(summary: run.summary)
                }
                .navigationTitle(L("nutriplan.analysis.title"))
                .navigationBarTitleDisplayMode(.inline)
            case .failed(let message):
                List {
                    Section {
                        Label(L("nutriplan.analysis.failed"), systemImage: "exclamationmark.triangle").foregroundStyle(Color.nutriWarning)
                        Text(message).font(.caption).foregroundStyle(.secondary)
                        Button(L("nutriplan.analysis.retry")) { model.rate(run) }
                        Button(L("nutriplan.analysis.manualInstead")) { run.state = .manual }
                    }
                    NutritionSection(summary: run.summary)
                }
                .navigationTitle(L("nutriplan.analysis.title"))
                .navigationBarTitleDisplayMode(.inline)
            case .manual:
                manual(run)
            }
        } else {
            ContentUnavailableView(L("nutriplan.analysis.missing"), systemImage: "chart.pie")
        }
    }

    /// Without the API: copy the prompt with the data to the Claude app, paste the answer back.
    private func manual(_ run: AnalysisRun) -> some View {
        List {
            Section {
                Text(model.aiEnabled ? L("nutriplan.analysis.noKey") : L("nutriplan.analysis.aiOff"))
                    .font(.subheadline)
                Button {
                    UIPasteboard.general.string = DietRating.manualPrompt(run.summary)
                    copied = true
                } label: {
                    Label(copied ? L("nutriplan.analysis.copied") : L("nutriplan.analysis.copyPrompt"), systemImage: copied ? "checkmark" : "doc.on.doc")
                }
                Button(L("nutriplan.settings.openAI")) { model.showSettings = true }
                    .font(.subheadline)
            }
            Section(L("nutriplan.analysis.pasteTitle")) {
                TextEditor(text: $pasted).font(.subheadline).frame(minHeight: 160)
                Button(L("nutriplan.analysis.saveAnswer")) { model.saveManualRating(pasted, for: run) }
                    .disabled(pasted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            NutritionSection(summary: run.summary)
        }
        .navigationTitle(L("nutriplan.analysis.title"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// A saved rating: the model's answer verbatim, without any framing text (BOT_SPEC §4.6),
/// then the input data in its own section.
struct AnalysisResultView: View {
    @Environment(AppModel.self) private var model
    var analysisID: Int64

    var body: some View {
        if let analysis = model.library.analyses.first(where: { $0.id == analysisID }) {
            List {
                Section {
                    Text(analysis.resultText)
                        .font(.subheadline)
                        .textSelection(.enabled)
                        .padding(.vertical, 4)
                }
                Section(L("nutriplan.analysis.input")) {
                    Text(analysis.inputText).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    let orders = model.library.orders.filter { analysis.orderIDs.contains($0.id) }
                    ForEach(orders) { order in
                        NavigationLink(value: Route.order(order.id)) {
                            Text(Format.date(order.createdAt)).font(.caption)
                        }
                    }
                    Text(analysis.source == .claude ? (analysis.model ?? "Claude") : L("nutriplan.analysis.manualSource"))
                        .font(.caption2).foregroundStyle(.tertiary)
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle(Format.shortDate(analysis.createdAt))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ShareLink(item: analysis.resultText) { Image(systemName: "square.and.arrow.up") }
            }
        } else {
            ContentUnavailableView(L("nutriplan.analysis.missing"), systemImage: "chart.pie")
        }
    }
}

/// Aggregated calories and macros of the selection (computed on the device, BOT_SPEC §5.4).
struct NutritionSection: View {
    var summary: NutritionSummary

    var body: some View {
        Section {
            row(L("nutriplan.nutrient.kcal"), summary.calories, L("nutriplan.unit.kcal"))
            row(L("nutriplan.nutrient.protein"), summary.protein, L("nutriplan.unit.g"))
            row(L("nutriplan.nutrient.fat"), summary.fat, L("nutriplan.unit.g"))
            row(L("nutriplan.nutrient.carbs"), summary.carbs, L("nutriplan.unit.g"))
            if summary.isIncomplete {
                Label(L("nutriplan.analysis.incomplete", summary.missingCount), systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(Color.nutriWarning)
            }
        } header: {
            Text(L("nutriplan.analysis.nutrition", summary.orderCount, summary.dishCount, summary.days))
        } footer: {
            Text(L("nutriplan.analysis.nutritionFooter"))
        }
    }

    private func row(_ title: String, _ total: Double, _ unit: String) -> some View {
        HStack {
            Text(title).font(.subheadline)
            Spacer()
            Text("\(Format.number(total, maxFractionDigits: 0)) \(unit)").font(.subheadline.monospacedDigit())
            Text(L("nutriplan.analysis.perDay", Format.number(summary.perDay(total), maxFractionDigits: 0)))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 90, alignment: .trailing)
        }
    }
}
