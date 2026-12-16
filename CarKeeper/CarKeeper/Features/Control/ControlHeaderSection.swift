import SwiftUI

// MARK: - Round 3 note
//
// Extracted out of `ControlView.swift`'s `controlHeader`/`bodyDetailCard`/
// `doorStates`/`trunkIsOpen`/`windowStates`/`statusLineText`/
// `sectionLabel`. None of this code read any `@State` that lives
// elsewhere in `ControlView` (it only ever read the `bodyDetail`/`carSel`
// values `ControlView` already has to compute anyway, and called back out
// through two closures) - a pure "render this body-status + car-picker
// card" responsibility with no hidden coupling, which is exactly the
// shape that should be its own view type instead of a dozen private
// methods on a 500-line `View`.
struct ControlVehicleHeaderCard: View {
    @Environment(AppStore.self) private var store
    let bodyDetail: BodyState?
    let carOptions: [(id: String, name: String)]
    let carIndex: Int
    let carCount: Int
    let onSelectCar: (Int) -> Void
    let onTapPart: (CarPart) -> Void

    @Environment(\.cardViewport) private var cardViewport

    var body: some View {
        VStack(alignment: .leading, spacing: TokensSpacing.md) {
            header
            if let bd = bodyDetail { bodyDetailCard(bd) }
        }
    }

    private var header: some View {
        let name = carOptions.indices.contains(carIndex) ? carOptions[carIndex].name : "未绑定车辆"

        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: TokensSpacing.sm) {
                if carCount > 1 {
                    Picker("车辆", selection: Binding(
                        get: { carIndex },
                        set: { onSelectCar($0) }
                    )) {
                        ForEach(Array(carOptions.enumerated()), id: \.offset) { idx, opt in
                            Text(opt.name).tag(idx)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .font(TokensTypo.subheadline.weight(.semibold))
                    .tint(TokensPalette.primary)
                    .accessibilityLabel(Text("切换车辆"))
                } else {
                    Text(name)
                        .font(TokensTypo.subheadline.weight(.semibold))
                        .foregroundStyle(TokensPalette.primary)
                        .lineLimit(1)
                }
                Spacer(minLength: TokensSpacing.sm)
                if let bd = bodyDetail {
                    DSChip(text: bd.summary, cls: bd.cls)
                        .accessibilityLabel(Text("车身状态：\(bd.summary)"))
                }
            }

            // Round 9 redesign: the 3D model used to sit on a flat
            // background with a single plain sentence underneath summing
            // up every door/window/hood/trunk state as one run-on string
            // ("四门已锁 · 车窗已关" or a joined list of everything open) -
            // the one place in the app that should feel like an
            // instrument-cluster readout instead read like a caption. A
            // soft radial "stage light" now sits behind the model for
            // depth, and the status line became a telltale strip: a
            // single affirming badge when everything is closed/locked, or
            // one glyph-and-label chip per open item when something
            // isn't - the same pattern a real dashboard warning strip
            // uses, not a sentence.
            ZStack {
                RadialGradient(colors: [TokensPalette.ambient.opacity(0.16), Color.clear],
                               center: .center, startRadius: 4, endRadius: 190)
                CarModelView(
                    doorCls: doorStates(),
                    trunkOpen: trunkIsOpen(),
                    windowCls: windowStates(),
                    onTapPart: { onTapPart($0) }
                )
                .aspectRatio(4.0 / 3.0, contentMode: .fit)
                .frame(maxHeight: carTopMaxHeight)
            }
            .padding(.vertical, TokensSpacing.sm)

            statusTelltaleStrip()
        }
    }

    private var carTopMaxHeight: CGFloat? {
        cardViewport.height > 0 ? cardViewport.height * 0.58 : nil
    }

    @ViewBuilder
    private func statusTelltaleStrip() -> some View {
        if let bd = bodyDetail {
            let windowBad: [BodyState.Row] = windowsSupported
                ? bd.windowRows.filter { $0.cls == "bad" } : []
            let bad = bd.doorRows.filter { $0.cls == "bad" }
                + windowBad
                + bd.extraRows.filter { $0.cls == "bad" }
            if bad.isEmpty {
                HStack(spacing: TokensSpacing.xs) {
                    Image(safeSymbol: "checkmark.seal.fill", fallback: "checkmark.seal.fill")
                        .font(TokensTypo.caption)
                        .foregroundStyle(TokensPalette.success)
                        .accessibilityHidden(true)
                    Text(closedSummary(bd))
                        .font(TokensTypo.footnote)
                        .foregroundStyle(TokensPalette.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .center)
            } else {
                HStack(spacing: TokensSpacing.sm) {
                    Spacer(minLength: 0)
                    ForEach(Array(bad.enumerated()), id: \.offset) { _, r in
                        HStack(spacing: TokensSpacing.xxs) {
                            Circle().fill(TokensPalette.warning).frame(width: 6, height: 6)
                            Text(r.label)
                                .font(TokensTypo.footnote)
                                .foregroundStyle(TokensPalette.warning)
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
        } else {
            Text("等待车辆上报")
                .font(TokensTypo.footnote)
                .foregroundStyle(TokensPalette.secondary)
                .frame(maxWidth: .infinity, alignment: .center)
        }
    }

    // 只有在真的拿到四门/四窗数据、且全部为 ok 时才敢下肯定句。
    // 字段缺失时返回「暂未上报」，不在没有证据时宣称车门车窗已关
    //（2026-12 复核 B1-LOCK-3 与三审复核）。
    private var windowsSupported: Bool {
        store.vehicle.carFeatures?.capability("StateWindow", isNEV: store.vehicle.isNEV) ?? true
    }

    private func closedSummary(_ bd: BodyState) -> String {
        let doorsClosed = bd.doorRows.count == 4 && bd.doorRows.allSatisfy { $0.cls == "ok" }
        let windowsClosed = windowsSupported && bd.windowRows.count == 4
            && bd.windowRows.allSatisfy { $0.cls == "ok" }
        if doorsClosed && windowsClosed { return "四门已锁 · 车窗已关" }
        if doorsClosed { return "四门已锁" }
        if windowsClosed { return "车窗已关" }
        return "暂未上报门窗状态"
    }

    private func doorStates() -> [String] {
        guard let bd = bodyDetail, bd.doorRows.count == 4 else { return ["na", "na", "na", "na"] }
        return ["左前门", "右前门", "左后门", "右后门"].map { name in
            bd.doorRows.first { $0.label == name }?.cls ?? "na"
        }
    }

    private func trunkIsOpen() -> Bool {
        guard let bd = bodyDetail else { return false }
        let all = bd.doorRows + bd.windowRows + bd.extraRows
        return all.first { $0.label.contains("后备箱") }?.cls == "bad"
    }

    // Round 38: parallel to doorStates() above and in the same 左前/右前/
    // 左后/右后 quadrant order BodyState.windowRows is built in (see
    // ControlBody.swift's winDefs), so CarModelView can now tint each
    // door by its own window's state instead of collapsing all four
    // windows into one Bool that used to paint every door at once.
    private func windowStates() -> [String] {
        guard windowsSupported, let bd = bodyDetail, bd.windowRows.count == 4 else {
            return ["na", "na", "na", "na"]
        }
        return ["左前窗", "右前窗", "左后窗", "右后窗"].map { name in
            bd.windowRows.first { $0.label == name }?.cls ?? "na"
        }
    }

    private func bodyDetailCard(_ bd: BodyState) -> some View {
        DSExpandGroup(title: "车身状态", trailing: bd.summary, trailingCls: bd.cls) {
            if !bd.doorRows.isEmpty {
                DSGroupRow(showsSeparator: true) { sectionLabel("车门") }
                ForEach(Array(bd.doorRows.enumerated()), id: \.offset) { idx, r in
                    DSGroupRow(showsSeparator: idx < bd.doorRows.count - 1) {
                        DSKeyValueRow(key: r.label, value: r.value, valueCls: r.cls)
                    }
                }
            }
            if windowsSupported && !bd.windowRows.isEmpty {
                DSGroupRow(showsSeparator: true) { sectionLabel("车窗") }
                ForEach(Array(bd.windowRows.enumerated()), id: \.offset) { idx, r in
                    DSGroupRow(showsSeparator: idx < bd.windowRows.count - 1) {
                        DSKeyValueRow(key: r.label, value: r.value, valueCls: r.cls)
                    }
                }
            }
            if !bd.extraRows.isEmpty {
                DSGroupRow(showsSeparator: true) { sectionLabel("舱盖/天窗") }
                ForEach(Array(bd.extraRows.enumerated()), id: \.offset) { idx, r in
                    DSGroupRow(showsSeparator: idx < bd.extraRows.count - 1) {
                        DSKeyValueRow(key: r.label, value: r.value, valueCls: r.cls)
                    }
                }
            }
            if !bd.lampRows.isEmpty {
                DSGroupRow(showsSeparator: false) {
                    VStack(alignment: .leading, spacing: TokensSpacing.sm) {
                        sectionLabel("灯光")
                        let lit = bd.lampRows.filter { $0.value == "亮" }
                        if !lit.isEmpty {
                            Text(lit.map { $0.label }.joined(separator: " · "))
                                .font(TokensTypo.footnote)
                                .foregroundStyle(TokensPalette.warning)
                        } else {
                            Text("全部关闭")
                                .font(TokensTypo.footnote)
                                .foregroundStyle(TokensPalette.secondary)
                        }
                    }
                    .padding(.vertical, TokensSpacing.sm)
                }
            }
        }
    }

    private func sectionLabel(_ t: String) -> some View {
        DSSectionHeader(title: t)
    }
}
