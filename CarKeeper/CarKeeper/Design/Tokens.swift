import SwiftUI
import UIKit

enum TokensPalette {
    static let canvas: Color = Color(uiColor: UIColor.systemGroupedBackground)
    static let surface: Color = Color(uiColor: UIColor.secondarySystemGroupedBackground)
    static let hairline: Color = Color(uiColor: UIColor.separator)
    static let track: Color = Color(uiColor: .quaternaryLabel)
    static let labelOnTint: Color = .white
    static let scrim: Color = .black
    /// 对比度测试与文字兜底用的纯黑/纯白，避免在调用点写字面量。
    static let ink: Color = .black
    static let paper: Color = .white
    static let lightSource: Color = .white
    // Round 8 redesign: the light-bar's own gradient used to resolve to a
    // flat white -> systemBlue ramp (it referenced `blue` above, the exact
    // same hue as the generic accent) - every battery/SOC bar in the app
    // looked identical to a plain iOS tint slider. Re-tuned to a signature
    // "electric" cyan -> indigo sweep so the one visualization every driver
    // checks multiple times a day (battery level) reads as something this
    // app designed on purpose, not a default control.
    static var lightBar: LinearGradient {
        LinearGradient(colors: [tokenColor(0x7CF2D0), tokenColor(0x22D3B8),
                                tokenColor(0x0A8FE0), tokenColor(0x3B63FA)],
                       startPoint: .leading, endPoint: .trailing)
    }
    static let primary: Color = Color(uiColor: .label)
    static let secondary: Color = Color(uiColor: .secondaryLabel)
    static let tertiary: Color = Color(uiColor: .tertiaryLabel)


    // Round 8 redesign: was a byte-for-byte copy of `UIColor.systemBlue`
    // (0,122,255) - the single most generic possible brand color, used as
    // the app-wide `.tint()` (see MapShellView) and the default accent on
    // every GlassCard/button/chip. Shifted a few degrees toward indigo and
    // slightly more saturated ("electric indigo", #3B5BFA-ish) so the whole
    // app reads as a designed identity instead of an unstyled system app -
    // still close enough to the original hue/lightness that every existing
    // contrast-on-label/contrast-on-white assumption elsewhere holds.
    static let accent: Color = tokenDynamic(light: (0.231, 0.357, 0.980),
                                            dark: (0.345, 0.455, 1.000))
    static var ambient: Color { accent }

    static let success: Color = tokenDynamic(light: (0.204, 0.780, 0.349),
                                             dark: (0.188, 0.820, 0.345))
    static let warning: Color = tokenDynamic(light: (1.000, 0.584, 0.000),
                                             dark: (1.000, 0.624, 0.039))
    static let error: Color = tokenDynamic(light: (1.000, 0.231, 0.188),
                                           dark: (1.000, 0.271, 0.227))
    static let info: Color = tokenDynamic(light: (0.000, 0.780, 0.745),
                                          dark: (0.400, 0.839, 1.000))

    // Round 8 redesign: signature two-tone gradients for the app's two
    // "hero" domains (battery/charge, and anything else that wants a
    // premium sheen) - additive tokens, nothing existing referenced these
    // names before, so no call site is affected by adding them.
    static var chargeGradient: LinearGradient {
        LinearGradient(colors: [tokenColor(0x22D3B8), tokenColor(0x34C759)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }
    static var heroGradient: LinearGradient {
        LinearGradient(colors: [tokenColor(0x5B7CFF), tokenColor(0x3B5BFA)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    private static let faceFill: Double = 0.5
    static var fillSubtle: Color { surface.opacity(0.22 * faceFill) }

    static var panel: Color { surface.opacity(0.34 * faceFill) }


    static let barFill: Color = tokenDynamic(light: (1, 1, 1),
                                             dark: (0.11, 0.11, 0.12),
                                             alpha: 0.55)
    static let glassDim: Color = tokenDynamic(light: (1, 1, 1),
                                              dark: (0, 0, 0),
                                              alpha: 0.35)


    static func statusColor(_ cls: String) -> Color {
        switch cls {
        case "ok", "normal": return success
        case "warn", "warning": return warning
        case "bad", "fault", "abnormal", "danger": return error
        case "charge", "charging": return info
        case "acc", "accent": return accent
        default: return secondary
        }
    }

    // 状态色作文字时，亮度不足会跌破 4.5:1（如浅色 success 在白底上）。
    // 在 tint / 黑 / 白三者里按与背景的实际对比度择优：色相能过就保留色相，
    // 过不了才退化到黑或白，避免把「错误红」这类深色也换成白字。
    static func onColor(_ tint: Color, on background: Color = TokensPalette.surface) -> Color {
        let tL = relativeLuminance(tint)
        let bL = relativeLuminance(background)
        let options: [(Double, Color)] = [
            (contrast(tL, bL), tint),
            (contrast(0, bL), ink),
            (contrast(1, bL), paper)
        ]
        return options.max(by: { $0.0 < $1.0 })?.1 ?? ink
    }

    static func contrast(_ a: Double, _ b: Double) -> Double {
        let hi = max(a, b), lo = min(a, b)
        return (hi + 0.05) / (lo + 0.05)
    }

    static func relativeLuminance(_ color: Color) -> Double {
        let (r, g, b) = components(color)
        func lin(_ c: Double) -> Double {
            guard c > 0.04045 else { return c / 12.92 }
            return pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b)
    }

    /// 取 sRGB 分量；灰阶色退到白色分量。动态色按当前 trait 解析。
    static func components(_ color: Color) -> (Double, Double, Double) {
        let ui = UIColor(color)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        if ui.getRed(&r, green: &g, blue: &b, alpha: &a) {
            return (Double(r), Double(g), Double(b))
        }
        var w: CGFloat = 0
        if ui.getWhite(&w, alpha: &a) {
            return (Double(w), Double(w), Double(w))
        }
        return (0, 0, 0)
    }

    // Round 23 audit (chart visual-encoding consistency): `ChargeView`
    // and `HomeModeHead` had each independently hand-written the exact
    // same SOC color rule (<20% error/red, 20-39% warning/orange,
    // >=40% success/green) as a private `socTint(_:)` function - true
    // duplication, not a real difference. Meanwhile `EnergyModel.socCls`
    // (ViewModels+Charge.swift) used a *different* two-tier rule (just
    // ok/bad at a 15% cutoff, no "warning" tier at all) for the exact
    // same SOC percentage - that `cls` string feeds `MapSpineReadouts`'
    // SOC `DSRing` tint and `ChargeView`'s own "电量较低" warning-text
    // color, so e.g. 17% SOC rendered red on the Charge page's hero
    // number but green on the map drawer's ring, and the "电量较低"
    // banner text itself painted green (since 15-29% counted as "ok")
    // right next to a same-page number already showing amber/red. This
    // is the single shared rule both private copies were already
    // agreeing on; `socCls` is the odd one out and is migrated to it
    // below (see ViewModels+Charge.swift/ChargeView.swift/
    // HomeModeHead.swift round 23 notes) - not the other way round,
    // since 20/40 was already the majority, already-consistent choice.
    static func socCls(_ pct: Int) -> String {
        switch pct {
        case ..<20: return "bad"
        case ..<40: return "warn"
        default: return "ok"
        }
    }
    static func socTint(_ pct: Int) -> Color { statusColor(socCls(pct)) }

    // Round 8 redesign: this used to be a literal transcription of six
    // stock iOS system colors (systemPurple/systemBlue/systemGreen/
    // systemTeal/systemIndigo/systemCyan) in their exact default
    // saturation - recognizable at a glance as "the iOS color picker
    // defaults" rather than a curated palette. Re-tuned to a cohesive,
    // slightly deeper/richer set that still spans six clearly distinct
    // hues (so per-tab identity is unaffected) but no longer matches any
    // single stock swatch exactly.
    static let pageAccents: [Color] = [tokenColor(0x8B5CF6), tokenColor(0x3B63FA),
                                       tokenColor(0x22B07D), tokenColor(0x12A5B0),
                                       tokenColor(0x6D5BD0), tokenColor(0x2AA9D8)]

    /// Round 8 redesign: blend toward white/black to derive a highlight or
    /// shadow shade from any existing Color token - used by `DSRing`'s
    /// gradient sweep and `GlassCard`'s accent wash so every call site that
    /// already passes a plain `Color` automatically gets a two-tone/glow
    /// treatment with zero API change.
    static func mix(_ color: Color, toward: Color, _ amount: Double) -> Color {
        let t = max(0, min(1, amount))
        let a = UIColor(color)
        let b = UIColor(toward)
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
        var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
        a.getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        b.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        return Color(red: Double(r1 + (r2 - r1) * CGFloat(t)),
                     green: Double(g1 + (g2 - g1) * CGFloat(t)),
                     blue: Double(b1 + (b2 - b1) * CGFloat(t)),
                     opacity: Double(a1 + (a2 - a1) * CGFloat(t)))
    }
}

/// Round 8 redesign: elevation presets for the soft ambient shadow under
/// elevated surfaces (GlassCard). New enum - nothing previously referenced
/// `TokensShadow`, so this is purely additive.
enum TokensShadow {
    // Round 13 dark-mode audit: this was a fixed `Color.black.opacity(0.16)`
    // in both modes. In light mode a 16%-black soft shadow reads clearly
    // against the light canvas/surface - that part was correct and is left
    // untouched. In dark mode the canvas/surface are already near-black
    // (systemGroupedBackground / secondarySystemGroupedBackground resolve
    // to very dark grays), so a black shadow at the same 16% opacity blends
    // into the background and is effectively invisible - every GlassCard
    // in the app (shared by StackCard.render/ArcStack, dozens of call
    // sites) silently lost the "elevated surface" cue this round 8 shadow
    // was added for, regressing back to the flat/pasted-on look round 8
    // explicitly tried to fix. A pure black shadow can't read against a
    // background that's already nearly black no matter how much opacity is
    // added, so instead of pushing opacity up (which still fights the same
    // problem and can muddy the hairline border), dark mode gets a subtle
    // cool-toned soft glow instead of a shadow: low-opacity white-ish light
    // (same role `TokensPalette.lightSource`/the card's own top highlight
    // already play) which actually separates a card from a dark canvas the
    // way a dark shadow would separate a card from a light one.
    // `tokenDynamic` below only takes one shared `alpha` for both
    // branches, and light/dark need different opacities here (0.16 vs
    // 0.22) as well as different hues, so this inlines the same
    // `UIColor { traits in ... }` dynamic-provider pattern `tokenDynamic`
    // uses internally, just with per-branch alpha - every reader of
    // `TokensShadow.cardColor` keeps the same `Color` type and picks this
    // up with no call-site change. Light branch is the exact original
    // `Color.black.opacity(0.16)` byte-for-byte - light mode is unchanged.
    static let cardColor: Color = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
        ? UIColor(red: 0.62, green: 0.70, blue: 1.00, alpha: 0.22)
        : UIColor(red: 0, green: 0, blue: 0, alpha: 0.16)
    })
    static let cardRadius: CGFloat = 18
    static let cardY: CGFloat = 10
    static let glowRadius: CGFloat = 22
}

enum TokensInk {
    static var primary: AnyShapeStyle { AnyShapeStyle(HierarchicalShapeStyle.primary) }
    static var secondary: AnyShapeStyle { AnyShapeStyle(HierarchicalShapeStyle.secondary) }
    static var tertiary: AnyShapeStyle { AnyShapeStyle(HierarchicalShapeStyle.tertiary) }
}


enum TokensSpacing {
    static let xxs = CGFloat(2)
    static let xs = CGFloat(4)
    static let sm = CGFloat(8)
    static let snug = CGFloat(12)
    static let md = CGFloat(16)
    static let lg = CGFloat(24)
    static let xl = CGFloat(32)
    static let xxl = CGFloat(48)
    static let xxxl = CGFloat(64)
    static let page = CGFloat(20)
    static let row = CGFloat(44)
}

enum TokensRadius {
    static let small = CGFloat(8)
    static let medium = CGFloat(12)
    static let large = CGFloat(20)
    static let card = CGFloat(26)
    static let pill = CGFloat(999)
}

enum TokensTypo {
    static let title = Font.title.weight(.semibold)
    static let title2 = Font.title2.weight(.semibold)
    static let title3 = Font.title3.weight(.semibold)
    static let headline = Font.headline
    static let body = Font.body
    static let subheadline = Font.subheadline
    static let footnote = Font.footnote
    static let caption = Font.caption
    static let caption2 = Font.caption2
    static let sectionLabel = Font.footnote

    static var subtitle: Font { Font.system(size: 17, weight: .regular) }
    static var micro: Font { Font.system(size: 11, weight: .regular) }

    // Round 5 arbitration：display/metric/digits 专门给"承载信息的数字"用
    // （SOC/评分/里程/温度等关键读数——ACStepperView 的温度大字、DSBigNumber、
    // DSStatStrip、HealthDataView 的评分圈、ScoreSection 等 26+ 文件 69+ 处），
    // 原来全部用固定 `Font.system(size:)`，用户调大系统字号后这些数字完全不会
    // 跟着放大。但这些数字大多摆在精确尺寸的圆环/卡片/固定高度容器里，如果直接
    // 用标准 Dynamic Type 等比缩放（最大可到 ~310%），很容易把那些容器撑爆、
    // 文字裁切——那会是比"不缩放"更糟的回归，且没有编译器/模拟器无法逐一肉眼
    // 验证每一处布局。折中方案：用 UIFontMetrics 做缩放，但把倍数封顶在 1.3x，
    // 在"完全不响应"和"等比缩放到可能撑爆布局"之间取一个风险可控、仍有真实
    // 无障碍收益的中间点。`fixed` 保持不变（主要用于纯装饰性图标尺寸，语义上
    // 本来就该是"固定"的）。
    private static func scaledSize(_ base: CGFloat, maxScale: CGFloat = 1.3) -> CGFloat {
        let scaled = UIFontMetrics.default.scaledValue(for: base)
        return min(max(scaled, base), base * maxScale)
    }

    static func display(_ size: CGFloat = 72, weight: Font.Weight = .ultraLight) -> Font {
        .system(size: scaledSize(size), weight: weight).monospacedDigit()
    }
    static func metric(_ size: CGFloat = 34) -> Font {
        .system(size: scaledSize(size), weight: .light).monospacedDigit()
    }
    // Round 7 arbitration: `data`/`dataSmall` are the two most-used fonts in
    // the app for key-value rows (DSKeyValueRow defaults to `dataSmall`,
    // DSRow/DSStatStrip use `data`) - 34+ call sites across TripsEventsView/
    // ChargeView/ControlHistorySection/HealthDataView/ControlView alone.
    // They used to be plain `Font.system(size:)` with zero Dynamic Type
    // response, while `display`/`metric`/`digits` right above already got
    // the capped `scaledSize` treatment for exactly this reason. Same fix,
    // smaller cap (1.2x) since these sit in ordinary list rows rather than
    // fixed-size circles/cards that would clip at the 1.3x used above.
    static let data = Font.system(size: scaledSize(17, maxScale: 1.2)).monospacedDigit()
    static let dataSmall = Font.system(size: scaledSize(15, maxScale: 1.2)).monospacedDigit()
    static func fixed(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight)
    }
    static func digits(_ size: CGFloat) -> Font {
        .system(size: scaledSize(size)).monospacedDigit()
    }
}

enum TokensMotion {
    static let tap = Animation.spring(response: 0.25, dampingFraction: 0.7)
    static let count = Animation.spring(response: 0.4, dampingFraction: 0.6)
    static let settle = Animation.spring(response: 0.34, dampingFraction: 1.0)
    static let press = Animation.spring(response: 0.30, dampingFraction: 0.86)
    static let value = Animation.spring(response: 0.36, dampingFraction: 0.88)
    static let fade = Animation.easeOut(duration: 0.20)
    static let draw = Animation.easeOut(duration: 1.1)
    static func resolved(_ base: Animation, reduceMotion: Bool) -> Animation {
        reduceMotion ? .easeInOut(duration: 0.2) : base
    }
}

// Round 18 audit: `.warning()`/`.error()` were defined from early on but
// had zero call sites anywhere in the app - every outcome-signalling spot
// used the binary `.result(ok)` (success/error only), including places
// that were reporting a *neutral, unconfirmed* outcome (CommandCenter's
// "60s elapsed, no terminal status yet") as a hard error buzz. This round
// gives the three levels an actual policy instead of leaving two of them
// unused: `.success()`/`.error()` stay reserved for a confirmed good/bad
// outcome the user was directly waiting on (a command finished, a login
// attempt resolved); `.warning()` is for a passive background read that
// quietly failed (ChargeView/HealthDataView/RawDataSection/
// VehicleTelemetryView/MessagesSection's auto-loads, the cold-start
// bootstrap toast) and for a result that came back *unconfirmed* rather
// than *wrong* (CommandCenter's timeout case) - lighter than `.error()`,
// but not silent either.
enum TokensHaptic {
    static func select() { UISelectionFeedbackGenerator().selectionChanged() }
    static func tap() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    static func error() { UINotificationFeedbackGenerator().notificationOccurred(.error) }
    static func warning() { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
    static func heavy() { UIImpactFeedbackGenerator(style: .heavy).impactOccurred() }
    static func result(_ ok: Bool) {
        if ok { success() } else { error() }
    }
}

enum TokensHair {
    static let line: CGFloat = 0.5
    static let border: CGFloat = 1
    static let inset: CGFloat = 16
}

enum TokensSize {
    static let tap: CGFloat = 44
    static let button: CGFloat = 50
    static let icon: CGFloat = 17
    static let iconColumn: CGFloat = 29
}

enum TokensTracking {
    static let label: CGFloat = 0.6
    static let title: CGFloat = -0.2
}

private func tokenColor(_ hex: UInt32, alpha: Double = 1) -> Color {
    Color(
        .sRGB,
        red: Double((hex >> 16) & 0xFF) / 255,
        green: Double((hex >> 8) & 0xFF) / 255,
        blue: Double(hex & 0xFF) / 255,
        opacity: alpha
    )
}

private func tokenDynamic(
    light: (CGFloat, CGFloat, CGFloat),
    dark: (CGFloat, CGFloat, CGFloat),
    alpha: CGFloat = 1
) -> Color {
    Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
        ? UIColor(red: dark.0, green: dark.1, blue: dark.2, alpha: alpha)
        : UIColor(red: light.0, green: light.1, blue: light.2, alpha: alpha)
    })
}
