import SwiftUI
import UIKit

// Round 35 split: large numeric/graphical "instrument" displays - the
// third slice of the former DS.swift (see DSContainers.swift's header for
// why this file exists). No signatures changed, only file location.

struct DSBigNumber: View {
    var value: String
    var unit: String? = nil
    var caption: String? = nil
    var size: CGFloat = 96
    var tint: Color = TokensPalette.primary
    var alignment: HorizontalAlignment = .leading
    // Round 8 redesign: `.ultraLight` at these sizes (44-96pt across
    // HealthDataView's score/ScoreSection/HomeModeHead/MapSpineReadouts)
    // reads as thin/washed-out rather than "premium minimal" once there is
    // no color or gradient treatment backing it up - one step heavier still
    // keeps the light, editorial feel this app is going for, but with
    // actual presence on screen. Every call site already passes `weight`
    // through or relies on this default, so all of them pick this up.
    var weight: Font.Weight = .thin

    var body: some View {
        VStack(alignment: alignment, spacing: TokensSpacing.sm) {
            HStack(alignment: .firstTextBaseline, spacing: TokensSpacing.xs) {
                Text(value)
                    .font(TokensTypo.display(size, weight: weight))
                    .tracking(-size * 0.035)
                    .foregroundStyle(tint)
                    .contentTransition(.numericText())
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                if let unit {
                    Text(unit)
                        .font(TokensTypo.metric(size * 0.30))
                        .foregroundStyle(TokensPalette.secondary)
                }
            }
            if let caption {
                Text(caption)
                    .font(TokensTypo.footnote)
                    .foregroundStyle(TokensPalette.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

struct DSLightBar: View {
    var progress: Double
    var height: CGFloat = 6
    var showsGlow: Bool = true
    var tint: LinearGradient? = nil
    @State private var revealed: Double = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var clamped: Double { max(0, min(1, progress)) }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width * revealed
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(TokensPalette.track)
                    .frame(height: height)
                if showsGlow && w > 1 {
                    Capsule()
                        .fill(tint ?? TokensPalette.lightBar)
                        .frame(width: w, height: height)
                        .blur(radius: 9)
                        .opacity(0.75)
                }
                Capsule()
                    .fill(tint ?? TokensPalette.lightBar)
                    .frame(width: w, height: height)
            }
            .frame(height: height)
            .frame(maxHeight: .infinity, alignment: .center)
        }
        .frame(height: height)
        .onAppear {
            withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : TokensMotion.draw) { revealed = clamped }
        }
        .onChange(of: clamped) { _, newValue in
            withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : TokensMotion.value) { revealed = newValue }
        }
        .accessibilityElement()
        .accessibilityLabel(Text("电量比例"))
        .accessibilityValue(Text("\(Int(clamped * 100))%"))
    }
}

struct DSRing<Content: View>: View {
    var progress: Double
    var tint: Color
    var size: CGFloat = 108
    var lineWidth: CGFloat = 12
    // Round 9 redesign: a full-circle progress ring reads as a generic
    // "percentage loader" no matter how richly the stroke itself is
    // dressed up - it is the exact silhouette of a stock UIKit spinner.
    // These three new parameters are all defaulted, so every existing
    // call site keeps compiling with no signature change, but the shape
    // itself becomes an automotive instrument-style gauge dial: a notch
    // at the bottom breaks the circle into a wide sweep, and tick marks
    // along that sweep read like a real dashboard dial rather than a
    // loading indicator.
    var gapDegrees: Double = 100
    var showsTicks: Bool = true
    var tickCount: Int = 28
    @ViewBuilder var content: Content

    private var clamped: Double { max(0, min(1, progress)) }
    private var gap: Double { max(0, min(300, gapDegrees)) }
    private var span: Double { 360 - gap }
    // Rotates the unrotated (east-origin, clockwise) trim so the arc's
    // start point lands just past the bottom gap, sweeping clockwise up
    // through the top and back down to just before the gap again.
    private var rotation: Double { 90 + gap / 2 }

    private var sweep: AngularGradient {
        AngularGradient(
            colors: [TokensPalette.mix(tint, toward: TokensPalette.lightSource, 0.45),
                    tint,
                    TokensPalette.mix(tint, toward: TokensPalette.scrim, 0.18),
                    tint,
                    TokensPalette.mix(tint, toward: TokensPalette.lightSource, 0.45)],
            center: .center, startAngle: .degrees(0), endAngle: .degrees(span)
        )
    }

    // angleTop: degrees measured clockwise from 12 o'clock (0 = top,
    // 90 = right, 180 = bottom, 270 = left) - matches how `rotation`/
    // `gap` are reasoned about above.
    private func tickPoint(_ angleTop: Double, radius: CGFloat, center: CGPoint) -> CGPoint {
        let rad = angleTop * .pi / 180
        return CGPoint(x: center.x + radius * CGFloat(sin(rad)),
                       y: center.y - radius * CGFloat(cos(rad)))
    }

    private var ticks: some View {
        GeometryReader { geo in
            let d = min(geo.size.width, geo.size.height)
            let outerR = d / 2 - lineWidth * 0.15
            let innerR = outerR - lineWidth * 0.95
            let center = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)
            let steps = max(1, tickCount)
            let majorEvery = max(1, steps / 6)
            Canvas { ctx, _ in
                for i in 0...steps {
                    let t = Double(i) / Double(steps)
                    let angleTop = 180 + gap / 2 + span * t
                    let isMajor = i % majorEvery == 0
                    let p1 = tickPoint(angleTop, radius: isMajor ? innerR - 2 : innerR, center: center)
                    let p2 = tickPoint(angleTop, radius: outerR, center: center)
                    var path = Path()
                    path.move(to: p1)
                    path.addLine(to: p2)
                    let active = t <= clamped
                    ctx.stroke(path,
                               with: .color(active ? tint.opacity(0.95) : TokensPalette.track.opacity(0.8)),
                               lineWidth: isMajor ? 1.6 : 1)
                }
            }
        }
        .frame(width: size, height: size)
        .allowsHitTesting(false)
    }

    var body: some View {
        ZStack {
            // Round 17: 真正尝试给精密仪表盘引入玻璃，而不是直接沿用"不建议
            // 做"的旧结论。做法是只在最底层加一片比刻度圈略小、嵌在圈内侧的
            // 玻璃表盘——刻度/指针扫光/数字（下面几层、`content`）都是这个
            // ZStack 里独立的兄弟视图，画在玻璃表盘的上面，不经过它的折射/
            // 模糊渲染管线，精度可读性不受影响。尝试过把刻度本身也做成玻璃
            // （即把 `ticks`/`sweep` 两个 stroke 层也套进 `dsGlass`），但
            // `glassEffect` 是作用在整块视图的渲染效果上，会连指针扫光的
            // 清晰描边一起折射模糊掉，经判断对"精确可读性"是净损害，所以
            // 刻度/指针这两层保持原样，只给表盘背景这一层做了玻璃化。
            Color.clear
                .frame(width: size - lineWidth * 1.2, height: size - lineWidth * 1.2)
                .dsGlass(in: Circle(), tier: .thin, hairline: false)
            Circle()
                .trim(from: 0, to: span / 360)
                .stroke(TokensPalette.track, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(rotation))
            if showsTicks {
                ticks
            }
            if clamped > 0.02 {
                Circle()
                    .trim(from: 0, to: (span / 360) * clamped)
                    .stroke(tint, style: StrokeStyle(lineWidth: lineWidth * 1.7, lineCap: .round))
                    .rotationEffect(.degrees(rotation))
                    .blur(radius: lineWidth * 0.5)
                    .opacity(0.35)
            }
            Circle()
                .trim(from: 0, to: (span / 360) * clamped)
                .stroke(sweep, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(rotation))
            content
        }
        .frame(width: size, height: size)
        .accessibilityElement(children: .contain)
    }
}
