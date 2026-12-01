import SwiftUI

// MARK: - Round 11 follow-up (data-mining UI hookup)
//
// `AN.tyreAsymmetry` (Models/Analysis+TyreHealth.swift) and
// `TyreHistoryStore` (Services/TyreHistoryStore.swift) have both been live
// since round 11 - `AppStore.swift`'s refresh loop already calls
// `AN.tyreAsymmetry(...)` and records the result into the history store on
// every control-cache update - but nothing in the Features tree ever read
// either one back out. `VM.tyreStatus`/`TyreModel` (per-tyre pressure +
// temperature, ViewModels+Control.swift) has the same problem one layer
// down: computed since round 6, never rendered anywhere except a debug
// raw-data dump (RawDataSection.swift) and the tiny "lowest tyre pressure"
// readout on the map spine. This card is the first real home for tyre
// pressure/temperature at all, and the first UI surface for the asymmetry
// signal: a per-tyre pressure/temperature table (existing `TyreModel`
// data), the asymmetry headline + status color (new), and a multi-day
// temperature-gap trend (new, same `DSTrendChart`/`DSTrendEmpty` pattern
// `ChargeView.cellHealthTrend` already established for the sibling
// cell-consistency score).
struct TyreCard: View {
    let tyre: TyreModel
    let asymmetry: TyreAsymmetry?

    var body: some View {
        VStack(alignment: .leading, spacing: TokensSpacing.xl) {
            pressureTable
            asymmetrySection
        }
        .accessibilityElement(children: .contain)
    }

    // MARK: - Per-tyre pressure / temperature (existing TyreModel, never
    // shown anywhere before this card)
    private var pressureTable: some View {
        VStack(alignment: .leading, spacing: TokensSpacing.sm) {
            DSSectionHeader(title: "四轮胎压 / 胎温", trailing: tyre.alarmText, trailingCls: tyre.alarmCls)
            VStack(spacing: 0) {
                ForEach(Array(tyre.items.enumerated()), id: \.element.id) { idx, item in
                    DSGroupRow(showsSeparator: idx < tyre.items.count - 1) {
                        DSKeyValueRow(
                            key: item.label,
                            value: tyreValueText(item),
                            valueCls: item.cls
                        )
                    }
                }
            }
            // Round 17: 这组轮胎行直接嵌在 GlassCard 内容区里（左右各缩进
            // `StackSpec.Card.padH`），用同心圆角让它的圆角跟外层卡片真正
            // 对齐，而不是各自取一个固定值凑巧看起来差不多；`minimum` 兜底，
            // 算不出同心值时退回原来的 `TokensRadius.medium`，视觉不会变差。
            .clipShape(.rect(corners: .concentric(minimum: .fixed(TokensRadius.medium)), isUniform: true))
            if tyre.tempRange != "--" {
                Text("胎温范围 \(tyre.tempRange)")
                    .font(TokensTypo.footnote)
                    .foregroundStyle(TokensPalette.secondary)
            }
        }
    }

    private func tyreValueText(_ item: TyreItem) -> String {
        var parts: [String] = []
        if item.kpa != "--" { parts.append("\(item.kpa) kPa") }
        if item.temp != "--" { parts.append("\(item.temp)℃") }
        return parts.isEmpty ? "--" : parts.joined(separator: " · ")
    }

    // MARK: - Asymmetry headline + trend (new this round)
    @ViewBuilder
    private var asymmetrySection: some View {
        if let asymmetry {
            VStack(alignment: .leading, spacing: TokensSpacing.sm) {
                DSSectionHeader(title: "胎温不对称")
                HStack(alignment: .firstTextBaseline, spacing: TokensSpacing.sm) {
                    Text(String(format: "%.1f", asymmetry.maxDiffC))
                        .font(TokensTypo.digits(34))
                        .foregroundStyle(TokensPalette.statusColor(asymmetry.cls))
                    Text("℃")
                        .font(TokensTypo.metric(18))
                        .foregroundStyle(TokensPalette.secondary)
                    DSChip(text: gradeText(asymmetry.cls), cls: asymmetry.cls)
                    Spacer(minLength: 0)
                }
                Text(asymmetry.headline)
                    .font(TokensTypo.footnote)
                    .foregroundStyle(TokensPalette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                tyreAsymmetryTrend
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(
                Text("胎温不对称，最大温差 \(String(format: "%.1f", asymmetry.maxDiffC)) 摄氏度，\(asymmetry.headline)")
            )
        } else {
            // Round 14: deliberately NOT given a `progress` ring. This
            // branch fires when the car simply hasn't reported all four
            // tyre temperatures yet (`asymmetry == nil`) - that is a
            // "waiting for the car" condition, not a "waiting for history
            // to accumulate" one, so there is no sampling interval or
            // point-count target to compute a ratio from. A fabricated
            // percentage here would imply accumulation that isn't
            // actually happening.
            DSTrendEmpty(icon: "thermometer.variable",
                         title: "暂无胎温数据",
                         message: "车端上报左右前后四轮温度后，这里会显示温差是否均衡。")
        }
    }

    private func gradeText(_ cls: String) -> String {
        switch cls {
        case AN.OK: return "均衡"
        case AN.WARN: return "关注"
        default: return "偏热"
        }
    }

    @ViewBuilder
    private var tyreAsymmetryTrend: some View {
        let points = TyreHistoryStore.shared.series(days: 7)
            .map { DSTrendChart.Point(t: $0.t, v: $0.v) }
        if points.count >= 2 {
            DSTrendChart(points: points, unit: "℃", tint: TokensPalette.statusColor(asymmetry?.cls ?? AN.OK),
                         height: 96, yDomain: 0...max(10, (points.map(\.v).max() ?? 10) + 2),
                         valueText: { String(format: "%.1f", $0) })
        } else {
            // Round 14: TyreHistoryStore records at most one point every
            // 15 minutes (Services/TyreHistoryStore.swift's `interval`).
            // 24h of coverage - same "shortest window that reads as a
            // trend" standard used for the SOC/cell-health trends above -
            // is 24*60/15 = 96 points. That is the denominator below,
            // not the literal `>= 2` above (which only gates whether the
            // chart can draw a line segment at all).
            let targetPoints = 96.0
            DSTrendEmpty(icon: "waveform.path.ecg",
                         title: "正在积累趋势",
                         message: "每个完整采样记一点，几天后显示温差走势。",
                         progress: min(1, Double(points.count) / targetPoints))
        }
    }
}
