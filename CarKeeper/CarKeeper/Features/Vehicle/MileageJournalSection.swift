
import Foundation
import Observation
import SwiftUI

enum TripCostType: String, CaseIterable, Identifiable, Codable {
    case charge = "charging"
    case fuel = "refuel"
    case parking = "parking"
    case maintenance = "maintenance"
    case toll = "toll"
    case wash = "carwash"
    case insurance = "insurance"

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .charge: return "充电"
        case .fuel: return "加油"
        case .parking: return "停车"
        case .maintenance: return "保养"
        case .toll: return "过路费"
        case .wash: return "洗车"
        case .insurance: return "保险"
        }
    }
    var icon: String {
        switch self {
        case .charge: return "bolt.fill"
        case .fuel: return "fuelpump.fill"
        case .parking: return "parkingsign.fill"
        case .maintenance: return "wrench.and.screwdriver.fill"
        case .toll: return "building.columns.fill"
        case .wash: return "drop.fill"
        case .insurance: return "shield.fill"
        }
    }
}

struct CostEntry: Identifiable, Codable {
    var id = UUID()
    let date: Date
    let type: TripCostType
    let amount: Double
    let note: String
    let odometerKm: Double?
}

@MainActor
@Observable
final class MileageTracker {
    static let shared = MileageTracker()

    private static let storageKey = "carkeeper_mileage_entries"
    var entries: [CostEntry]

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.storageKey),
           let decoded = try? JSONDecoder().decode([CostEntry].self, from: data) {
            entries = decoded.sorted { $0.date > $1.date }
        } else {
            entries = []
        }
    }

    func addEntry(_ entry: CostEntry) {
        entries.insert(entry, at: 0)
        entries.sort { $0.date > $1.date }
        persist()
    }

    func deleteEntry(_ id: UUID) {
        entries.removeAll { $0.id == id }
        persist()
    }

    func clearAll() {
        entries = []
        UserDefaults.standard.removeObject(forKey: Self.storageKey)
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(entries) {
            UserDefaults.standard.set(data, forKey: Self.storageKey)
        }
    }
}

struct MileageJournalSection: View {
    private let tracker = MileageTracker.shared
    @State private var showAddSheet = false
    @State private var showClearConfirm = false
    @State private var selectedType: TripCostType = .charge
    @State private var amountText: String = ""
    @State private var noteText: String = ""

    private let months = ["本月", "上月", "全部"]
    @State private var currentPeriod = 0

    var body: some View {
        VStack(alignment: .leading, spacing: TokensSpacing.lg) {

            DSSegmentPicker(options: months.indices.map { (value: $0, title: months[$0]) },
                            selection: $currentPeriod,
                            label: "账期")

            costBreakdownSection

            entriesSection

            Button { showAddSheet = true } label: {
                Label("添加记录", systemImage: "plus.circle.fill")
                    .font(TokensTypo.body.weight(.semibold))
            }
            .buttonStyle(DSPrimaryButtonStyle())

            if !tracker.entries.isEmpty {
                Button("清空全部记录", role: .destructive) { showClearConfirm = true }
                    .font(TokensTypo.caption)
                    .buttonStyle(.plain)
            }
        }
        .sheet(isPresented: $showAddSheet) {
            AddCostEntrySheet(selectedType: $selectedType, amountText: $amountText, noteText: $noteText)
                .onAppear { amountText = "" ; noteText = "" }
        }
        .confirmationDialog("清空全部里程记账？",
                            isPresented: $showClearConfirm,
                            titleVisibility: .visible) {
            Button("清空 \(tracker.entries.count) 条记录", role: .destructive) {
                tracker.clearAll()
            }
            Button("取消", role: .cancel) { }
        } message: {
            Text("只存本机，清空不可恢复")
        }
    }


    private var periodRange: (start: Date, end: Date?)? {
        let cal = Calendar.current
        let now = Date()
        switch currentPeriod {
        case 0:
            guard let start = cal.date(from: cal.dateComponents([.year, .month], from: now)) else { return nil }
            return (start, nil)
        case 1:
            guard let thisMonth = cal.date(from: cal.dateComponents([.year, .month], from: now)),
                  let start = cal.date(byAdding: .month, value: -1, to: thisMonth) else { return nil }
            return (start, thisMonth)
        default:
            return nil
        }
    }

    private var periodEntries: [CostEntry] {
        guard let range = periodRange else { return tracker.entries }
        return tracker.entries.filter { entry in
            if let end = range.end, entry.date >= end { return false }
            return entry.date >= range.start
        }
    }

    private func total(_ type: TripCostType) -> Double {
        periodEntries.filter { $0.type == type }.map(\.amount).reduce(0, +)
    }

    // Round 9 redesign: this used to be a `DSGroup` of 7 identical
    // key-value rows plus a "总计" row at the bottom - a flat list that
    // gives every cost type the exact same visual weight regardless of
    // how much of the spend it actually represents. Replaced with a
    // composition view: the total as a dominant number up top, a
    // proportional segmented bar showing the spend mix at a glance, and
    // a compact color-keyed legend underneath instead of 7 full-height
    // list rows.
    private var costBreakdownSection: some View {
        let totalAmt = TripCostType.allCases.reduce(0) { $0 + total($1) }
        let items = TripCostType.allCases.map { (type: $0, amt: total($0)) }.filter { $0.amt > 0 }
        return VStack(alignment: .leading, spacing: TokensSpacing.md) {
            HStack(alignment: .firstTextBaseline, spacing: TokensSpacing.xxs) {
                Text("¥")
                    .font(TokensTypo.metric(18))
                    .foregroundStyle(TokensPalette.secondary)
                Text(String(format: "%.1f", totalAmt))
                    .font(TokensTypo.display(38, weight: .semibold))
                    .foregroundStyle(TokensPalette.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text("本账期支出")
                    .font(TokensTypo.footnote)
                    .foregroundStyle(TokensPalette.secondary)
                    .padding(.leading, TokensSpacing.xs)
            }

            if items.isEmpty {
                Text("还没有记录")
                    .font(TokensTypo.footnote)
                    .foregroundStyle(TokensPalette.secondary)
            } else {
                GeometryReader { geo in
                    HStack(spacing: TokensSpacing.xxs) {
                        ForEach(Array(items.enumerated()), id: \.offset) { idx, item in
                            RoundedRectangle(cornerRadius: 2, style: .continuous)
                                .fill(costColor(idx))
                                .frame(width: max(4, geo.size.width
                                                   * CGFloat(item.amt / max(totalAmt, 0.01))))
                        }
                    }
                }
                .frame(height: 10)

                VStack(spacing: TokensSpacing.xs) {
                    ForEach(Array(items.enumerated()), id: \.offset) { idx, item in
                        HStack(spacing: TokensSpacing.sm) {
                            Circle().fill(costColor(idx)).frame(width: 7, height: 7)
                            Text(item.type.displayName)
                                .font(TokensTypo.footnote)
                                .foregroundStyle(TokensPalette.primary)
                            Spacer(minLength: TokensSpacing.sm)
                            Text(String(format: "¥%.1f", item.amt))
                                .font(TokensTypo.dataSmall)
                                .foregroundStyle(TokensPalette.secondary)
                        }
                    }
                }
            }
        }
        .dsSurface(padding: TokensSpacing.md, radius: TokensRadius.medium)
    }

    private func costColor(_ idx: Int) -> Color {
        TokensPalette.pageAccents[idx % TokensPalette.pageAccents.count]
    }

    private var entriesSection: some View {
        DSGroup(title: "明细",
                trailing: "\(periodEntries.count)",
                footer: periodEntries.isEmpty ? "还没有记录" : "长按可删除") {
            ForEach(periodEntries) { entry in
                DSGroupRow {
                    CostEntryRow(entry: entry)
                }
                .contextMenu {
                    Button("删除", role: .destructive) { tracker.deleteEntry(entry.id) }
                }
            }
        }
    }
}

struct AddCostEntrySheet: View {
    @Binding var selectedType: TripCostType
    @Binding var amountText: String
    @Binding var noteText: String
    @Environment(\.dismiss) private var dismiss
    @State private var showTypePicker = false
    @State private var selectedDate = Date()
    @State private var odometerText: String = ""
    // Round 27: 这张表单原本三个文本输入框（金额/备注/里程）互相之间完全没有
    // 焦点关联，填完金额只能手动点下一个框。补一个本地 FocusState 让它们按
    // "金额→备注→里程"顺序串联；.decimalPad 没有回车键，用键盘工具条按钮，
    // 默认键盘的备注框则用 submitLabel+onSubmit。不改 Double(amountText) 等
    // 既有解析/保存逻辑。
    private enum Field: Hashable { case amount, note, odometer }
    @FocusState private var focusedField: Field?

    var body: some View {
        NavigationStack {
            Form {
                Section("类型") {
                    Picker("费用类型", selection: $selectedType) {
                        ForEach(TripCostType.allCases) { type in
                            Label {
                                Text(type.displayName)
                            } icon: {
                                Image(safeSymbol: type.icon, fallback: "doc.text.fill")
                            }
                            .tag(type)
                        }
                    }
                }
                Section("金额") {
                    TextField("金额（元）", text: $amountText)
                        .keyboardType(.decimalPad)
                        .focused($focusedField, equals: .amount)
                        .accessibilityLabel(Text("金额，单位元"))
                        .toolbar {
                            ToolbarItemGroup(placement: .keyboard) {
                                Spacer()
                                Button("下一步") { focusedField = .note }
                            }
                        }
                    TextField("备注（可选）", text: $noteText)
                        .focused($focusedField, equals: .note)
                        .accessibilityLabel(Text("备注，可留空"))
                        .submitLabel(.next)
                        .onSubmit { focusedField = .odometer }
                }
                Section("日期") {
                    DatePicker("日期", selection: $selectedDate, displayedComponents: .date)
                }
                Section("里程（可选）") {
                    TextField("当前里程 km", text: $odometerText)
                        .keyboardType(.decimalPad)
                        .focused($focusedField, equals: .odometer)
                        .accessibilityLabel(Text("当前里程，单位公里"))
                        .toolbar {
                            ToolbarItemGroup(placement: .keyboard) {
                                Spacer()
                                Button("完成") { focusedField = nil }
                            }
                        }
                }
            }
            .navigationTitle("添加记录")
            .navigationBarTitleDisplayMode(.inline)
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        if let amount = Double(amountText), amount > 0 {
                            let entry = CostEntry(
                                date: selectedDate,
                                type: selectedType,
                                amount: amount,
                                note: noteText,
                                odometerKm: Double(odometerText)
                            )
                            MileageTracker.shared.addEntry(entry)
                            dismiss()
                        }
                    }
                    .disabled(Double(amountText) == nil || Double(amountText)! <= 0)
                }
            }
        }
    }
}

struct CostEntryRow: View {
    let entry: CostEntry
    var body: some View {
        HStack(spacing: TokensSpacing.sm) {
            Image(safeSymbol: entry.type.icon, fallback: "doc.text.fill")
                .font(TokensTypo.headline)
                .frame(width: 36, height: 36)
                .background(TokensPalette.ambient.opacity(0.15))
                .clipShape(Circle())
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: TokensSpacing.xxs) {
                Text(entry.type.displayName)
                    .font(TokensTypo.body)
                    .foregroundStyle(TokensPalette.primary)
                Text(entry.note.isEmpty
                     ? entry.date.formatted(date: .omitted, time: .standard)
                     : entry.note)
                    .font(TokensTypo.caption)
                    .foregroundStyle(TokensPalette.secondary)
            }

            Spacer(minLength: TokensSpacing.sm)

            VStack(alignment: .trailing, spacing: TokensSpacing.xxs) {
                Text("-¥\(entry.amount, specifier: "%.2f")")
                    .font(TokensTypo.data)
                    .foregroundStyle(TokensPalette.error)
                if let km = entry.odometerKm {
                    Text(String(format: "%.0f km", km))
                        .font(TokensTypo.caption2)
                        .foregroundStyle(TokensPalette.tertiary)
                }
            }
        }
    }
}
