import SwiftUI
import NutriPlanCore

/// The shopping list of an order (BOT_SPEC §4.2 D and the History card §4.5): prices are the
/// snapshot taken at confirmation, lines can be ticked while shopping.
struct OrderDetailView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    var orderID: Int64
    @State private var confirmRepeat = false
    @State private var confirmDelete = false

    var body: some View {
        if let order = model.library.orders.first(where: { $0.id == orderID }) {
            content(order)
        } else {
            ContentUnavailableView(L("nutriplan.order.missing"), systemImage: "cart")
        }
    }

    private func content(_ order: Order) -> some View {
        @Bindable var model = model
        let products = model.library.productsByID
        let groups = Dictionary(grouping: order.items.filter { !model.hideChecked || !$0.checked }) { item in
            products[item.productID]?.category?.trimmingCharacters(in: .whitespaces).nilIfEmpty ?? L("nutriplan.product.noCategory")
        }
        let unlinked = model.unlinkedNeeds(for: order.dishes)
        let unpriced = model.unpricedCount(order)
        return List {
            Section {
                TotalsView(totals: order.totals)
                HStack {
                    Text(L("nutriplan.order.bought", order.checkedCount, order.items.count))
                        .font(.subheadline)
                    Spacer()
                    ProgressView(value: Double(order.checkedCount), total: Double(max(order.items.count, 1)))
                        .frame(width: 90)
                }
            } footer: {
                Text(L("nutriplan.order.snapshotNote"))
            }

            // Reminder: after shopping, Claude adds products and prices from a photo of the order.
            if !unlinked.isEmpty || unpriced > 0 {
                Section {
                    ForEach(unlinked, id: \.self) { UnlinkedNeedRow(need: $0) }
                    if unpriced > 0 {
                        Text(L("nutriplan.order.unpriced", unpriced)).font(.caption).foregroundStyle(.secondary)
                    }
                } header: {
                    Text(unlinked.isEmpty ? L("nutriplan.order.afterShopping") : L("nutriplan.plan.unlinked", unlinked.count))
                } footer: {
                    Label(L("nutriplan.order.photoHint"), systemImage: "camera")
                }
            }

            if order.items.isEmpty {
                Section { Text(L("nutriplan.plan.noItems")).font(.subheadline).foregroundStyle(.secondary) }
            }

            ForEach(groups.keys.sorted(), id: \.self) { category in
                Section(category) {
                    ForEach(groups[category] ?? []) { item in
                        if let product = products[item.productID] {
                            row(item, product)
                        }
                    }
                }
            }

            Section(L("nutriplan.order.dishes")) {
                ForEach(order.dishes, id: \.recipeID) { dish in
                    NavigationLink(value: Route.recipe(dish.recipeID)) {
                        HStack {
                            Text(model.library.recipe(dish.recipeID)?.title ?? "—").font(.subheadline)
                            Spacer()
                            Text("×\(dish.times)").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .environment(\.defaultMinListRowHeight, 36)
        .navigationTitle(Format.shortDate(order.createdAt))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                ShareLink(item: ShoppingListText.make(order: order, products: products, unlinked: unlinked)) {
                    Image(systemName: "square.and.arrow.up")
                }
                Menu {
                    Toggle(L("nutriplan.order.hideChecked"), isOn: $model.hideChecked)
                    Button(L("nutriplan.order.checkAll"), systemImage: "checkmark.circle") {
                        model.write { try $0.setAllChecked(orderID: order.id, true) }
                    }
                    Button(L("nutriplan.order.uncheckAll"), systemImage: "circle") {
                        model.write { try $0.setAllChecked(orderID: order.id, false) }
                    }
                    Divider()
                    Button(L("nutriplan.order.repeat"), systemImage: "arrow.clockwise") { confirmRepeat = true }
                    Button(L("nutriplan.order.delete"), systemImage: "trash", role: .destructive) { confirmDelete = true }
                } label: { Image(systemName: "ellipsis.circle") }
            }
        }
        .confirmationDialog(L("nutriplan.order.repeatTitle"), isPresented: $confirmRepeat, titleVisibility: .visible) {
            Button(L("nutriplan.order.repeat")) { model.repeatOrder(order) }
            Button(L("nutriplan.common.cancel"), role: .cancel) {}
        } message: {
            Text(L("nutriplan.order.repeatMessage"))
        }
        .confirmationDialog(L("nutriplan.order.deleteTitle"), isPresented: $confirmDelete, titleVisibility: .visible) {
            Button(L("nutriplan.order.delete"), role: .destructive) {
                dismiss()
                model.write { try $0.deleteOrder(id: order.id) }
            }
            Button(L("nutriplan.common.no"), role: .cancel) {}
        }
    }

    private func row(_ item: ShoppingItem, _ product: Product) -> some View {
        HStack(spacing: 10) {
            Image(systemName: item.checked ? "checkmark.circle.fill" : "circle")
                .font(.title3)
                .foregroundStyle(item.checked ? Color.nutriAccent : Color.secondary)
            ShoppingLineRow(product: product, item: item)
                .opacity(item.checked ? 0.45 : 1)
                .strikethrough(item.checked)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            model.write { try $0.setChecked(itemID: item.id, !item.checked) }
        }
        .contextMenu {
            if let url = model.tescoURL(for: product) {
                Button(L("nutriplan.product.openTesco"), systemImage: "safari") { openURL(url) }
            }
            Button(L("nutriplan.product.card"), systemImage: "shippingbox") { model.open(.product(product.id), in: model.tab) }
        }
        .swipeActions(edge: .leading) {
            if let url = model.tescoURL(for: product) {
                Button { openURL(url) } label: { Label("Tesco", systemImage: "safari") }.tint(.blue)
            }
        }
    }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
