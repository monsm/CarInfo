import SwiftUI

struct SplashView: View {
    @State private var progress: CGFloat = 0
    @State private var dissolved = false
    @State private var brandGlow: CGFloat = 0

    let duration: TimeInterval = 1.1

    var body: some View {
        ZStack {
            VStack(spacing: TokensSpacing.xxl) {
                // Round 9 redesign: a flat rounded-square badge in one
                // solid ambient fill - the very first thing a driver
                // sees reused the same plain swatch every icon container
                // elsewhere in the app used to use. Switched to the same
                // gradient-plus-glow badge language this round applied
                // to the avatar/onboarding badges, so the brand mark
                // itself looks considered from the first frame.
                ZStack {
                    Circle()
                        .fill(RadialGradient(colors: [TokensPalette.accent.opacity(0.32), Color.clear],
                                             center: .center, startRadius: 2, endRadius: 86))
                        .frame(width: 150, height: 150)
                    Circle()
                        .fill(TokensPalette.heroGradient)
                        .frame(width: 80, height: 80)
                    Image(safeSymbol: "car.side.fill", fallback: "car.side.fill")
                        .font(TokensTypo.fixed(32, weight: .light))
                        .foregroundStyle(TokensPalette.labelOnTint)
                        .accessibilityHidden(true)
                }
                .opacity(brandGlow)

                VStack(spacing: TokensSpacing.sm) {
                    Text("长安车管家")
                        .font(TokensTypo.fixed(28, weight: .semibold))
                        .foregroundStyle(TokensPalette.primary)
                        .tracking(TokensTracking.title)

                    Text("CHANGAN CONNECT")
                        .font(TokensTypo.caption2)
                        .foregroundStyle(TokensPalette.tertiary)
                        .tracking(4)
                }

                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 1)
                            .fill(TokensPalette.track)
                            .frame(height: 2)
                        RoundedRectangle(cornerRadius: 1)
                            .fill(TokensPalette.lightBar)
                            .frame(width: geo.size.width * progress, height: 2)
                    }
                }
                .frame(width: 160, height: 2)
                .padding(.top, TokensSpacing.md)
                .accessibilityHidden(true)
            }
            .padding(.horizontal, TokensSpacing.page)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("长安车管家，正在启动"))
        .onAppear {
            withAnimation(.linear(duration: duration)) {
                progress = 1.0
            }
            // Round 37: this assignment used to sit outside any
            // withAnimation block, so the badge snapped from 0 to full
            // opacity in a single frame while the progress bar beside it
            // eased in smoothly - a jump-cut next to a glide, on the
            // first screen the app shows.
            withAnimation(.easeOut(duration: 0.5)) {
                brandGlow = 1.0
            }

            DispatchQueue.main.asyncAfter(deadline: .now() + duration) {
                withAnimation(.easeOut(duration: 0.4)) {
                    dissolved = true
                }
            }
        }
        .scaleEffect(dissolved ? 0.95 : 1)
        .opacity(dissolved ? 0 : 1)
    }
}
