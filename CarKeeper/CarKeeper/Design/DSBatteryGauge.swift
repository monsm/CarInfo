import SwiftUI

/// Round 9 redesign: ChargeView's hero visualization used to be a thin
/// capsule progress bar (`DSLightBar`) wearing a battery-flavored
/// gradient - recognizable as "a progress bar", not as a battery. This
/// draws an actual battery silhouette: a rounded shell, a protruding
/// electrode nub on the right edge, ten internal segment dividers, and an
/// animated glow-backed fill - so the single number drivers check most on
/// this page (SOC%) sits inside a shape that reads as "battery" at a
/// glance instead of a generic slider.
struct DSBatteryGauge: View {
    var progress: Double
    var tint: Color
    var height: CGFloat = 86
    var segments: Int = 10
    @State private var revealed: Double = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var clamped: Double { max(0, min(1, progress)) }

    var body: some View {
        GeometryReader { geo in
            let nubWidth = max(6, geo.size.width * 0.035)
            let bodyWidth = max(0, geo.size.width - nubWidth - 2)
            let corner = height * 0.22
            let inset: CGFloat = max(3, height * 0.07)
            let innerWidth = max(0, bodyWidth - inset * 2)
            let innerHeight = max(0, height - inset * 2)

            ZStack(alignment: .leading) {
                // Round 17: 同 DSRing 的判断——只给电池外壳背景这一层做
                // 玻璃化尝试，描边、填充色阶、分段线、电极触头都保持原样
                // 不套进 glassEffect,避免电量这个核心数字旁边的精确视觉
                // 元素被折射/模糊。未填充的那一段壳体会露出真玻璃质感,
                // 已填充的那一段仍是实色渐变,两者对比能让人一眼看出
                // "这是电量,不是纯粹的装饰玻璃"。
                Color.clear
                    .frame(width: bodyWidth, height: height)
                    .dsGlass(in: RoundedRectangle(cornerRadius: corner, style: .continuous),
                            tier: .thin, hairline: false)
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .stroke(TokensPalette.track, lineWidth: 2.5)
                    .frame(width: bodyWidth, height: height)

                RoundedRectangle(cornerRadius: max(2, corner - inset), style: .continuous)
                    .fill(LinearGradient(colors: [tint.opacity(0.55), tint],
                                         startPoint: .leading, endPoint: .trailing))
                    .frame(width: innerWidth * revealed, height: innerHeight)
                    .shadow(color: tint.opacity(revealed > 0.05 ? 0.5 : 0), radius: 8)
                    .padding(.leading, inset)
                    .frame(width: bodyWidth, height: height, alignment: .leading)

                HStack(spacing: 0) {
                    ForEach(0..<max(1, segments), id: \.self) { i in
                        if i > 0 {
                            Rectangle()
                                .fill(TokensPalette.canvas.opacity(0.9))
                                .frame(width: 1.4)
                        }
                        Color.clear
                    }
                }
                .frame(width: innerWidth, height: innerHeight)
                .padding(.leading, inset)
                .allowsHitTesting(false)

                RoundedRectangle(cornerRadius: nubWidth * 0.4, style: .continuous)
                    .fill(TokensPalette.track)
                    .frame(width: nubWidth, height: height * 0.42)
                    .offset(x: bodyWidth + 2)
            }
            .frame(width: geo.size.width, height: height)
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
