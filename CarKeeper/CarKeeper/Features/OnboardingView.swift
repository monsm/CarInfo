
import SwiftUI

enum OnboardingPage: String, CaseIterable, Identifiable {
    case connect = "connect"
    case location = "location"
    case pin = "pin"

    var id: String { rawValue }
    var title: String {
        switch self {
        case .connect: return "绑定车辆"
        case .location: return "开启定位"
        case .pin: return "设置控车码"
        }
    }
    var description: String {
        switch self {
        case .connect: return "车辆已经绑定在你的账号下，登录后会自动出现"
        case .location: return "车辆位置由车自己上报；开启后地图标出你的位置"
        case .pin: return "首次发送控车指令时，系统会引导你设置一个 4-6 位的控车码"
        }
    }
    var icon: String {
        switch self {
        case .connect: return "car.fill"
        case .location: return "location.fill"
        case .pin: return "lock.fill"
        }
    }
}

struct OnboardingView: View {
    @State private var currentPage = 0
    @AppStorage("carkeeper_onboarding_seen") private var onboardingSeen = false

    var body: some View {
        VStack(spacing: 0) {
            TabView(selection: $currentPage) {
                ForEach(OnboardingPage.allCases) { page in
                    onboardingPage(page)
                        // Round 37 fix: this was `.tag(page.rawValue)` (a
                        // String) while `currentPage` is an Int - SwiftUI
                        // does not type-check tag/selection matching at
                        // compile time, so this silently never matched at
                        // runtime. Swiping did not update `currentPage`,
                        // and the "下一步"/"完成" button's `currentPage +=
                        // 1` did not actually move the TabView. Tagging by
                        // index makes both directions work for the first
                        // time.
                        .tag(OnboardingPage.allCases.firstIndex(of: page) ?? 0)
                }
            }
            // Round 37: the system page control used to run here
            // (indexDisplayMode: .always) - a flat gray/white dot row that
            // never picked up `pageTint(page)`, the one accent this screen
            // otherwise uses to make each step visually distinct. It was
            // the only "undesigned" control left on this screen. Replaced
            // with hand-drawn dots that pick up the same per-page accent,
            // so the pager position reads as part of the same color
            // sequence as the badge above it rather than a stock default.
            .tabViewStyle(PageTabViewStyle(indexDisplayMode: .never))

            pageDots
                .padding(.top, TokensSpacing.sm)

            HStack {
                Button("跳过") {
                    onboardingSeen = true
                }
                .font(TokensTypo.footnote)
                .foregroundStyle(TokensPalette.secondary)

                Spacer(minLength: TokensSpacing.md)

                Button(currentPage < OnboardingPage.allCases.count - 1 ? "下一步" : "完成") {
                    withAnimation(TokensMotion.press) {
                        if currentPage < OnboardingPage.allCases.count - 1 {
                            currentPage += 1
                        } else {
                            onboardingSeen = true
                        }
                    }
                }
                .font(TokensTypo.body.weight(.semibold))
                .buttonStyle(DSPrimaryButtonStyle(fullWidth: false))
            }
            .padding(.horizontal, TokensSpacing.page)
            .padding(.vertical, TokensSpacing.lg)
        }
    }

    private func onboardingPage(_ page: OnboardingPage) -> some View {
        VStack(spacing: TokensSpacing.lg) {
            // Round 9 redesign: the same flat ambient-colored square badge
            // repeated for all three steps - no sense that this is a
            // sequence, each step visually identical but for its glyph.
            // Gave each page its own accent (same `pageAccents` palette
            // used to tell app tabs apart) inside a circular badge with a
            // soft glow halo, so the onboarding flow reads as a sequence
            // of distinct moments rather than one template reused three
            // times.
            ZStack {
                Circle()
                    .fill(
                        RadialGradient(colors: [pageTint(page).opacity(0.35), Color.clear],
                                      center: .center, startRadius: 4, endRadius: 90)
                    )
                    .frame(width: 160, height: 160)
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [
                                pageTint(page),
                                TokensPalette.mix(pageTint(page), toward: TokensPalette.scrim, 0.25),
                            ],
                            startPoint: .topLeading, endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 96, height: 96)
                Image(safeSymbol: page.icon, fallback: "car.fill")
                    .font(TokensTypo.fixed(40))
                    .foregroundStyle(TokensPalette.labelOnTint)
                    .accessibilityHidden(true)
            }

            VStack(spacing: TokensSpacing.snug) {
                Text(page.title)
                    .font(TokensTypo.fixed(28, weight: .semibold))
                    .foregroundStyle(TokensPalette.primary)

                Text(page.description)
                    .font(TokensTypo.body)
                    .foregroundStyle(TokensPalette.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, TokensSpacing.xl)
            }

            if page == .connect {
                ExampleCard(title: "示例车牌", value: "京A·12345")
            } else if page == .location {
                ExampleCard(title: "定位权限", value: "用于标出你的位置")
            } else {
                ExampleCard(title: "控车码长度", value: "4-6 位数字")
            }
        }
        .padding()
    }

    private func pageTint(_ page: OnboardingPage) -> Color {
        let i = OnboardingPage.allCases.firstIndex(of: page) ?? 0
        let all = TokensPalette.pageAccents
        return all.indices.contains(i) ? all[i] : TokensPalette.ambient
    }

    // Round 37: hand-drawn replacement for the system page control (see
    // the Round 37 note above the TabView). Deliberately not routed
    // through UIPageControl.appearance() - that API is a global proxy
    // affecting every page control app-wide, which would be a surprising
    // side effect for anyone adding a second paged view later. A plain
    // SwiftUI HStack has no such reach.
    private var pageDots: some View {
        HStack(spacing: TokensSpacing.sm) {
            ForEach(Array(OnboardingPage.allCases.enumerated()), id: \.element.id) { idx, page in
                Capsule()
                    .fill(idx == currentPage ? pageTint(page) : TokensPalette.tertiary.opacity(0.3))
                    .frame(width: idx == currentPage ? 16 : 6, height: 6)
                    .animation(TokensMotion.tap, value: currentPage)
            }
        }
        // The system PageIndexViewStyle this replaces announced "page N
        // of M" by default; carrying that forward explicitly rather than
        // hiding this element avoids losing that cue for VoiceOver users.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("第 \(currentPage + 1) 页，共 \(OnboardingPage.allCases.count) 页"))
    }
}

struct ExampleCard: View {
    let title: String
    let value: String

    var body: some View {
        DSGroup {
            DSGroupRow {
                DSKeyValueRow(key: title, value: value, mono: false)
            }
        }
        .padding(.horizontal, TokensSpacing.xxxl)
    }
}

struct OnboardingView_Previews: PreviewProvider {
    static var previews: some View {
        OnboardingView()
    }
}
