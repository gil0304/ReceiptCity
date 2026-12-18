import Charts
import SwiftUI

/// The month's breakdown, trend and receipt list. Receipts can be edited or deleted here.
struct RecordsView: View {
    @EnvironmentObject private var store: ReceiptCityStore
    @Environment(\.dismiss) private var dismiss
    @State private var editing: ReceiptDraft?

    var body: some View {
        NavigationStack {
            List {
                if store.monthReceipts.isEmpty {
                    ContentUnavailableView("記録なし", systemImage: "doc.text")
                        .listRowBackground(Color.clear)
                } else {
                    donutSection
                }
                trendSection
                if !store.monthReceipts.isEmpty {
                    categorySection
                    receiptSection
                }
            }
            .navigationTitle(monthTitle(store.displayMonth))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("閉じる") { dismiss() }
                }
            }
        }
        .sheet(item: $editing) { draft in
            ReceiptConfirmationSheet(
                draft: draft,
                onCancel: { editing = nil },
                onDelete: { id in
                    store.delete(id)
                    editing = nil
                },
                onSave: { confirmed in
                    _ = store.save(confirmed, focus: false)
                    editing = nil
                }
            )
        }
    }

    private var donutSection: some View {
        Section {
            Chart(store.categoryTotals) { total in
                SectorMark(angle: .value("金額", total.amount), innerRadius: .ratio(0.62), angularInset: 1.5)
                    .foregroundStyle(total.category.color)
                    .cornerRadius(3)
            }
            .chartBackground { _ in
                VStack(spacing: 2) {
                    Text(yen(store.city.totalAmount))
                        .font(.title3.bold().monospacedDigit())
                    Text("\(store.monthReceipts.count)件")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(height: 190)
            .padding(.vertical, 8)
            .accessibilityLabel("カテゴリ別の内訳")
        }
    }

    private var categorySection: some View {
        Section("カテゴリ") {
            ForEach(store.categoryTotals) { total in
                HStack(spacing: 10) {
                    CategoryBadge(category: total.category, size: 26)
                    Text(total.category.name)
                    Spacer()
                    Text(yen(total.amount))
                        .monospacedDigit()
                    Text(percent(total.amount))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 40, alignment: .trailing)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private var trendSection: some View {
        Section("推移") {
            let totals = store.monthTotals(count: 6)
            Chart(totals) { total in
                BarMark(
                    x: .value("月", total.month, unit: .month),
                    y: .value("金額", total.amount)
                )
                .foregroundStyle(
                    Calendar.current.isDate(total.month, equalTo: store.displayMonth, toGranularity: .month)
                        ? Color.accentColor : Color.accentColor.opacity(0.35)
                )
                .cornerRadius(4)
            }
            .chartXAxis {
                AxisMarks(values: .stride(by: .month)) { _ in
                    AxisValueLabel(format: .dateTime.month(.defaultDigits), centered: true)
                }
            }
            .chartYAxis {
                AxisMarks { value in
                    AxisGridLine()
                    AxisValueLabel {
                        if let amount = value.as(Int.self) { Text(compactYen(amount)) }
                    }
                }
            }
            .frame(height: 160)
            .padding(.vertical, 8)
        }
    }

    private var receiptSection: some View {
        Section("レシート") {
            ForEach(store.monthReceipts) { receipt in
                Button { editing = store.draft(for: receipt) } label: {
                    HStack(spacing: 10) {
                        CategoryBadge(category: receipt.category, size: 26)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(receipt.storeName)
                                .lineLimit(1)
                            Text(receipt.purchasedAt, format: .dateTime.month().day().hour().minute())
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(yen(receipt.totalAmount))
                            .monospacedDigit()
                    }
                }
                .foregroundStyle(.primary)
                .swipeActions {
                    Button(role: .destructive) { store.delete(receipt.id) } label: {
                        Label("削除", systemImage: "trash")
                    }
                }
            }
        }
    }

    private func percent(_ amount: Int) -> String {
        guard store.city.totalAmount > 0 else { return "" }
        return "\(Int((Double(amount) / Double(store.city.totalAmount) * 100).rounded()))%"
    }

    private func compactYen(_ amount: Int) -> String {
        amount >= 10_000 ? "\(amount / 10_000)万" : "\(amount)"
    }
}

/// Confirms a scanned receipt, or edits an existing one when `draft.recordID` is set.
struct ReceiptConfirmationSheet: View {
    @State private var editable: ReceiptDraft
    @State private var isConfirmingDelete = false
    var onCancel: () -> Void
    var onDelete: ((UUID) -> Void)?
    var onSave: (ReceiptDraft) -> Void

    init(
        draft: ReceiptDraft,
        onCancel: @escaping () -> Void,
        onDelete: ((UUID) -> Void)? = nil,
        onSave: @escaping (ReceiptDraft) -> Void
    ) {
        _editable = State(initialValue: draft)
        self.onCancel = onCancel
        self.onDelete = onDelete
        self.onSave = onSave
    }

    private var isEditing: Bool { editable.recordID != nil }

    var body: some View {
        NavigationStack {
            Form {
                if let image = editable.image {
                    Section {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                            .frame(maxHeight: 220)
                            .frame(maxWidth: .infinity)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .accessibilityLabel("レシート画像")
                    }
                }

                Section {
                    TextField("店名", text: $editable.storeName)
                    HStack {
                        Text("金額")
                        TextField("0", value: $editable.totalAmount, format: .number)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                            .monospacedDigit()
                    }
                    DatePicker("日時", selection: $editable.purchasedAt)
                    Picker("カテゴリ", selection: $editable.category) {
                        ForEach(ExpenseCategory.allCases) { category in
                            Text(category.name).tag(category)
                        }
                    }
                    TextField("メモ", text: $editable.memo, axis: .vertical)
                }

                if isEditing, onDelete != nil {
                    Section {
                        Button("削除", role: .destructive) { isConfirmingDelete = true }
                            .frame(maxWidth: .infinity)
                    }
                }
            }
            .navigationTitle(isEditing ? "編集" : (editable.rawOCRText.isEmpty ? "手入力" : "確認"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("キャンセル", role: .cancel, action: onCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isEditing ? "保存" : "追加") { onSave(editable) }
                        .fontWeight(.bold)
                        .disabled(editable.totalAmount <= 0)
                }
            }
            .confirmationDialog("このレシートを削除しますか？", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
                Button("削除", role: .destructive) {
                    if let id = editable.recordID { onDelete?(id) }
                }
            }
        }
        .presentationDetents([.large])
    }
}
