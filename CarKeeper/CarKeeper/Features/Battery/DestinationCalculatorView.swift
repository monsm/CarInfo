import SwiftUI


struct DestinationCalculatorSection: View {
    @Environment(AppStore.self) private var store
    @State private var distance = ""
    @State private var canReach: Bool?
    // Round 27: .decimalPad 没有回车键，输完距离后用户只能点别处才能收起键盘；
    // 补一个本地 FocusState，配合键盘工具条的"完成"按钮，不涉及 calculate() 逻辑。
    @FocusState private var distanceFocused: Bool

    var body: some View {
        DSSection(title: "目的地续航", footer: footer) {
            DSGroupRow {
                HStack(spacing: TokensSpacing.sm) {
                    TextField("目的地距离", text: $distance)
                        .keyboardType(.decimalPad)
                        .font(TokensTypo.body)
                        .focused($distanceFocused)
                        .accessibilityLabel(Text("目的地距离，单位公里"))
                        .accessibilityHint(Text("填好公里数后点算一算"))
                        .toolbar {
                            ToolbarItemGroup(placement: .keyboard) {
                                Spacer()
                                Button("完成") { distanceFocused = false }
                            }
                        }
                    Text("km")
                        .font(TokensTypo.footnote)
                        .foregroundStyle(TokensPalette.secondary)
                        .accessibilityHidden(true)
                    Button("算一算") { calculate() }
                        .font(TokensTypo.footnote.weight(.semibold))
                        .foregroundStyle(TokensPalette.ambient)
                        .disabled(Double(distance) == nil)
                        .accessibilityHint(Text("按当前续航留 15% 余量估算能否到达"))
                        // Round 7 arbitration: editing the distance field
                        // used to leave the previous calculation's result
                        // on screen until the user tapped "算一算" again -
                        // easy to misread a stale "够用" as the answer for
                        // the number currently in the box.
                }
            }
            .onChange(of: distance) { _, _ in canReach = nil }
            if let reach = canReach {
                DSGroupRow(showsSeparator: false) {
                    DSKeyValueRow(key: "能否到达",
                                  value: reach ? "够用" : "可能不够",
                                  valueCls: reach ? "ok" : "warn")
                }
            }
        }
    }

    private var footer: String {
        guard let reach = canReach else {
            return "按当前续航留 15% 余量估算。"
        }
        return reach
            ? "按当前续航留 15% 余量算，够用。"
            : "按当前续航留 15% 余量算，可能不够。"
    }

    private func calculate() {
        guard let dist = Double(distance), dist > 0 else { canReach = nil; return }
        let e = VM.energy(store.caches, store.vehicle.car)
        guard e.range != "--", let range = Double(e.range), range > 0 else {
            canReach = nil
            return
        }
        guard e.socKnown else {
            canReach = nil
            return
        }
        let usable = e.socPct > 0 ? range * 0.85 : 0
        let reach = usable >= dist
        canReach = reach
        // Round 35: this result used to be a silent label swap - matching
        // the same success/error buzz every other instant-answer action in
        // the app already uses (PIN check, command results, ...).
        TokensHaptic.result(reach)
    }
}
