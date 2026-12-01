
import SwiftUI
import Charts
import Foundation

struct ScoreSection: View {
    private let store = AppStore.shared

    private var efforts: [Double] {
        store.trip.tripHistory.compactMap { $0.avgEfficiency }
    }

    private var percents: [Double] {
        store.trip.tripHistory.compactMap { $0.kmPerPercent }
    }

    private var score: DriveScore { DriveScore(efforts: efforts, percents: percents) }

    private var usesPercent: Bool { score.usesPercent }
    private var metric: [Double] { score.metric }
    private var baseline: Double? { score.baseline }
    private var energyScore: Int? { score.energy }
    private var steadyScore: Int? { score.steady }
    private var hitScore: Int? { score.hit }
    private var overallScore: Int? { score.overall }
    private var grade: String? { score.grade }

    private var scoreTint: Color {
        guard let s = overallScore else { return TokensPalette.tertiary }
        switch s {
        case 80...: return TokensPalette.success
        case 60..<80: return TokensPalette.info
        case 40..<60: return TokensPalette.warning
        default: return TokensPalette.error
        }
    }


    var body: some View {
        Group {
            VStack(alignment: .leading, spacing: TokensSpacing.lg) {
                hero

                if overallScore == nil {
                    emptyState
                } else {
                    dimensions
                    perTrip
                }

                caveat
            }
        }
        .accessibilityLabel(Text("驾驶评分详情"))
    }

    // Round 9 redesign: this used to be a left-aligned "64pt number + 等级
    // 文字" row, unrelated in shape to the health-score gauge the rest of
    // the app now uses for "overall score out of 100" readouts. Moved to
    // the same centered `DSRing` gauge-panel pattern as HealthDataView's
    // score section, so the two "score out of 100" moments in the app
    // (health, driving) share one visual language instead of two.
    private var hero: some View {
        VStack(spacing: TokensSpacing.md) {
            if let s = overallScore {
                DSRing(progress: Double(s) / 100.0, tint: scoreTint,
                       size: 136, lineWidth: 13, gapDegrees: 104,
                       showsTicks: true, tickCount: 22) {
                    VStack(spacing: TokensSpacing.xxs) {
                        Text("\(s)")
                            .font(TokensTypo.display(44, weight: .semibold))
                            .foregroundStyle(scoreTint)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                        if let g = grade {
                            Text("等级 \(g)")
                                .font(TokensTypo.caption)
                                .foregroundStyle(scoreTint)
                        }
                    }
                }
                .accessibilityLabel(Text("驾驶评分"))
                .accessibilityValue(Text("\(s) 分"))
            } else {
                DSRing(progress: 0, tint: TokensPalette.tertiary,
                       size: 136, lineWidth: 13, gapDegrees: 104, showsTicks: false) {
                    Text("—")
                        .font(TokensTypo.display(44))
                        .foregroundStyle(TokensPalette.tertiary)
                }
            }

            VStack(spacing: TokensSpacing.xs) {
                Text("\(store.trip.tripHistory.count) 段行程 · 其中 \(percents.count) 段有每 1% SOC 的续航读数")
                    .font(TokensTypo.caption)
                    .foregroundStyle(TokensPalette.secondary)
                    .multilineTextAlignment(.center)

                Text(usesPercent
                     ? "每 1% SOC 的续航，基准是自己的中位数"
                     : "基准 \(Int(DriveScore.baselineEfficiency)) kWh/100km · 每高出 1 度扣 4 分")
                    .font(TokensTypo.caption2)
                    .foregroundStyle(TokensPalette.tertiary)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var dimensions: some View {
        VStack(alignment: .leading, spacing: TokensSpacing.md) {
            DSSectionHeader(title: "三项来源")
            dimRow(usesPercent ? "续航" : "能耗", "bolt.fill", energyScore, TokensPalette.info,
                   note: usesPercent ? "平均续航 vs 自己的中位数"
                                    : "平均电耗 vs 基准")
            dimRow("平稳", "waveform.path.ecg", steadyScore, TokensPalette.success,
                   note: metric.count >= 3
                       ? "读数一致程度"
                       : "至少 3 段有读数")
            dimRow("达标", "checkmark.seal.fill", hitScore, TokensPalette.accent,
                   note: usesPercent ? "达中位数九成的占比"
                                    : "电耗不超基准的占比")
        }
    }

    private func dimRow(_ title: String, _ icon: String, _ value: Int?,
                        _ tint: Color, note: String) -> some View {
        VStack(alignment: .leading, spacing: TokensSpacing.sm) {
            HStack(spacing: TokensSpacing.sm) {
                Image(safeSymbol: icon, fallback: "gauge")
                    .font(TokensTypo.caption)
                    .foregroundStyle(value == nil ? TokensPalette.tertiary : tint)
                Text(title)
                    .font(TokensTypo.subheadline)
                    .foregroundStyle(TokensPalette.primary)
                Spacer(minLength: 0)
                Text(value.map { "\($0)" } ?? "—")
                    .font(TokensTypo.digits(15).monospacedDigit())
                    .foregroundStyle(value == nil ? TokensPalette.tertiary : tint)
            }

            if let v = value {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(TokensPalette.track)
                            .frame(height: 5)
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(tint)
                            .frame(width: geo.size.width * CGFloat(v) / 100, height: 5)
                    }
                }
                .frame(height: 5)
            }

            Text(note)
                .font(TokensTypo.caption2)
                .foregroundStyle(TokensPalette.tertiary)
        }
    }

    private struct ScorePoint: Identifiable {
        let id: Int
        let v: Int
    }

    @ViewBuilder
    private var perTrip: some View {
        let recent = Array(store.trip.tripHistory.prefix(8)).reversed()
        let base = baseline
        let points: [ScorePoint] = recent.enumerated().compactMap { idx, t in
            guard let base else { return nil }
            let v = usesPercent ? t.kmPerPercent : t.avgEfficiency
            guard let v else { return nil }
            return ScorePoint(id: idx + 1,
                              v: DriveScore.efficiencyPoints(v, baseline: base,
                                                      lowerIsBetter: !usesPercent))
        }
        if points.count >= 2 {
            VStack(alignment: .leading, spacing: TokensSpacing.sm) {
                DSSectionHeader(title: "逐段得分",
                                trailing: usesPercent ? "只看续航" : "只看电耗")
                Chart {
                    ForEach(points) { p in
                        LineMark(x: .value("第几段", p.id), y: .value("得分", p.v))
                            .foregroundStyle(TokensPalette.accent.opacity(0.6))
                        PointMark(x: .value("第几段", p.id), y: .value("得分", p.v))
                            .foregroundStyle(scoreTint)
                    }
                }
                .chartYScale(domain: 0...100)
                .frame(height: 130)
                // Round 7 arbitration: Swift Charts renders nothing for
                // VoiceOver by default - this was the only chart in the app
                // still missing the accessibility summary pattern that
                // ChargeView/DSTrendChart already established elsewhere.
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text("逐段得分趋势"))
                .accessibilityValue(Text(chartAccessibilitySummary(points)))
            }
        } else {
            emptyNotice("至少两段才连得成线")
        }
    }

    private func chartAccessibilitySummary(_ points: [ScorePoint]) -> String {
        guard let first = points.first, let last = points.last else { return "没有数据" }
        let values = points.map(\.v)
        let maxV = values.max() ?? 0
        let minV = values.min() ?? 0
        return "共 \(points.count) 段，最新 \(last.v) 分（第一段 \(first.v) 分），最高 \(maxV) 分，最低 \(minV) 分"
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: TokensSpacing.sm) {
            DSSectionHeader(title: "还没有评分")
            emptyNotice("还没有一段行程留下读数。")
            emptyNotice("跑一段路、熄火，就会自动生成行程")
                .font(TokensTypo.footnote)
                .foregroundStyle(TokensPalette.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(TokensSpacing.md)
        .background {
            // Round 17: 同心圆角，`minimum` 兜底到原来的 `TokensRadius.medium`。
            ConcentricRectangle(corners: .concentric(minimum: .fixed(TokensRadius.medium)), isUniform: true)
                .fill(TokensPalette.panel)
        }
    }

    private var caveat: some View {
        VStack(alignment: .leading, spacing: TokensSpacing.sm) {
            Text("为什么只有三项")
                .font(TokensTypo.caption.weight(.semibold))
                .foregroundStyle(TokensPalette.secondary)
            Text("车端不提供加速度、踏板、转向角。")
                .font(TokensTypo.caption2)
                .foregroundStyle(TokensPalette.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func emptyNotice(_ text: String) -> some View {
        Text(text)
            .font(TokensTypo.caption)
            .foregroundStyle(TokensPalette.tertiary)
            .fixedSize(horizontal: false, vertical: true)
    }
}
