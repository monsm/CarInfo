
import SwiftUI
import Charts


struct DSTrendChart: View {
    struct Point: Identifiable {
        var id: String { "\(t.timeIntervalSince1970)-\(v)" }
        let t: Date
        let v: Double
    }

    var points: [Point]
    var unit: String

    static func lttb(_ points: [Point], threshold: Int) -> [Point] {
        guard threshold >= 3, points.count > threshold else { return points }
        var sampled: [Point] = []
        sampled.reserveCapacity(threshold)
        sampled.append(points[0])
        let every = Double(points.count - 2) / Double(threshold - 2)
        var a = 0
        for i in 0..<(threshold - 2) {
            let avgStart = min(Int(floor(Double(i + 1) * every)) + 1, points.count)
            let avgEnd = min(Int(floor(Double(i + 2) * every)) + 1, points.count)
            var avgT = 0.0, avgV = 0.0
            let avgCount = avgEnd - avgStart
            if avgCount > 0 {
                for j in avgStart..<avgEnd {
                    avgT += points[j].t.timeIntervalSince1970
                    avgV += points[j].v
                }
                avgT /= Double(avgCount)
                avgV /= Double(avgCount)
            } else {
                avgT = points[min(avgStart, points.count - 1)].t.timeIntervalSince1970
                avgV = points[min(avgStart, points.count - 1)].v
            }
            let rangeStart = min(Int(floor(Double(i) * every)) + 1, points.count - 1)
            let rangeEnd = min(Int(floor(Double(i + 1) * every)) + 1, points.count)
            var maxArea = -1.0
            var nextA = rangeStart
            let ax = points[a].t.timeIntervalSince1970
            let ay = points[a].v
            for j in rangeStart..<max(rangeStart + 1, rangeEnd) {
                let area = abs((ax - avgT) * (points[j].v - ay)
                               - (ax - points[j].t.timeIntervalSince1970) * (avgV - ay)) * 0.5
                if area > maxArea {
                    maxArea = area
                    nextA = j
                }
            }
            sampled.append(points[nextA])
            a = nextA
        }
        sampled.append(points[points.count - 1])
        return sampled
    }
    var tint: Color
    var height: CGFloat = 148
    var yDomain: ClosedRange<Double>? = nil
    var valueText: (Double) -> String = { String(format: "%.0f", $0) }

    private var domain: ClosedRange<Double> {
        if let yDomain { return yDomain }
        let values = points.map(\.v)
        guard let lo = values.min(), let hi = values.max() else { return 0...1 }
        if hi - lo < 0.5 { return (lo - 1)...(hi + 1) }
        let pad = (hi - lo) * 0.18
        return (lo - pad)...(hi + pad)
    }

    private var plotted: [Point] {
        points.count > 200 ? Self.lttb(points, threshold: 200) : points
    }

    var body: some View {
        Chart {
            ForEach(plotted) { p in
                AreaMark(
                    x: .value("时间", p.t),
                    y: .value(unit, p.v)
                )
                .foregroundStyle(
                    // Round 8 redesign: flat single-hue fade -> a slightly
                    // richer two-stop fade (brighter just under the line,
                    // same end point) so trend charts read as a deliberate
                    // "glow under the line" rather than a plain opacity
                    // ramp. Same `tint` input, no API change.
                    LinearGradient(colors: [tint.opacity(0.28), tint.opacity(0.10), tint.opacity(0.01)],
                                   startPoint: .top, endPoint: .bottom)
                )
                .interpolationMethod(.monotone)

                LineMark(
                    x: .value("时间", p.t),
                    y: .value(unit, p.v)
                )
                .foregroundStyle(tint)
                .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                .interpolationMethod(.monotone)
            }
            ForEach(plotted.suffix(1)) { last in
                PointMark(
                    x: .value("时间", last.t),
                    y: .value(unit, last.v)
                )
                .foregroundStyle(tint)
                .symbolSize(46)
            }
        }
        .chartYScale(domain: domain)
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                    .foregroundStyle(TokensPalette.hairline)
                AxisValueLabel {
                    if let v = value.as(Double.self) {
                        Text(valueText(v))
                            .font(TokensTypo.caption2)
                            .foregroundStyle(TokensPalette.tertiary)
                    }
                }
            }
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { value in
                AxisGridLine()
                    .foregroundStyle(TokensPalette.hairline.opacity(0.6))
                AxisValueLabel {
                    if let d = value.as(Date.self) {
                        Text(Self.axisTime(d))
                            .font(TokensTypo.caption2)
                            .foregroundStyle(TokensPalette.tertiary)
                    }
                }
            }
        }
        .frame(height: height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("趋势图，共 \(points.count) 个采样点"))
        .accessibilityValue(Text(points.last.map { "最新 \(valueText($0.v)) \(unit)" } ?? "暂无数据"))
    }

    private static func axisTime(_ d: Date) -> String {
        Calendar.current.isDateInToday(d)
            ? d.formatted(date: .omitted, time: .shortened)
            : d.formatted(.dateTime.month().day().hour())
    }
}



// MARK: - Round 14 redesign (empty-state emotional design pass)
//
// Was a static icon + two lines of text, no sense of progress or of
// being "alive" - every one of this component's 5 call sites is a case
// where the underlying history store genuinely *is* accumulating points
// in the background (or, for one call site, genuinely is not - waiting
// on the car to report data at all, not on time to pass), so a user
// looking at this had no way to tell "coming back later will actually
// help" from "this is broken".
//
// `progress` is new and optional, default nil. When a call site can
// compute a *real* ratio - current accumulated points over a
// deliberately-chosen "meaningful trend" target point count derived
// from that store's own sampling interval (see each call site's own
// comment for how its target was picked - never the literal `>= 2`
// technical minimum the chart itself gates on, which is far too low to
// read as a trend) - it passes that ratio and the static icon becomes a
// small `DSRing` (the same progress-ring primitive already used by
// `HealthDataView`/`ACStepperView`/`ScoreSection`/`ControlHistorySection`/
// `MapSpineReadouts`, not a new shape) with the icon nested inside it.
// When no honest denominator exists for a call site, `progress` stays
// nil and the icon stays a plain icon - no fabricated percentage.
//
// Motion: a one-shot reveal on appear (ring sweeps in / icon fades in),
// using the same `TokensMotion.draw` + `reduceMotion` fallback pattern
// `DSLightBar`/`ACStepperView` already use elsewhere, not a
// `repeatForever` pulse - this project has no `repeatForever` animation
// anywhere (verified with `ripgrep`), and a view that is empty precisely
// because the car/background loop hasn't produced new data yet is not a
// place to spend a perpetual animation's battery cost for a payoff
// (users don't stare at this screen) that one-shot motion already gives.
struct DSTrendEmpty: View {
    var icon: String
    var title: String
    var message: String
    /// 0...1, how far a store genuinely is toward a "meaningful" trend.
    /// nil (default) when no honest denominator exists for this call
    /// site - see the type-level comment above.
    var progress: Double? = nil

    @State private var appeared = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var clamped: Double? { progress.map { max(0, min(1, $0)) } }

    var body: some View {
        HStack(alignment: .top, spacing: TokensSpacing.md) {
            glyph
            VStack(alignment: .leading, spacing: TokensSpacing.xxs) {
                Text(title)
                    .font(TokensTypo.subheadline.weight(.semibold))
                    .foregroundStyle(TokensPalette.primary)
                Text(message)
                    .font(TokensTypo.footnote)
                    .foregroundStyle(TokensPalette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, TokensSpacing.xs)
        .accessibilityElement(children: .combine)
        .onAppear {
            withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : TokensMotion.draw) {
                appeared = true
            }
        }
    }

    @ViewBuilder
    private var glyph: some View {
        if let clamped {
            DSRing(progress: appeared ? clamped : 0, tint: TokensPalette.tertiary,
                   size: 28, lineWidth: 3, showsTicks: false) {
                Image(safeSymbol: icon, fallback: "chart.xyaxis.line")
                    .font(TokensTypo.fixed(10, weight: .light))
                    .foregroundStyle(TokensPalette.tertiary)
            }
            .accessibilityHidden(true)
        } else {
            Image(safeSymbol: icon, fallback: "chart.xyaxis.line")
                .font(TokensTypo.fixed(20, weight: .light))
                .foregroundStyle(TokensPalette.tertiary)
                .frame(width: 28)
                .opacity(appeared ? 1 : 0.45)
                .accessibilityHidden(true)
        }
    }
}
