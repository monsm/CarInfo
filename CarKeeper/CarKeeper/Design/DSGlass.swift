import SwiftUI


/// Round 17: 材质层级。Liquid Glass 的 `Glass` 类型本身只有 `.clear`/`.regular`
/// 两档基础材质，没有 UIKit `UIBlurEffect.Style` 那种 ultraThin/thin/thick 细分；
/// 这个层级是我们在它之上建的语义层，把"该用多透的玻璃 + 要不要叠暗化衬底"
/// 这两件事按场景固化下来，而不是每个调用点各自猜一个 dim 值。
enum DSGlassTier {
    /// 小型浮动元素：导航/地图上的圆形按钮、徽标胶囊、吐司条——底下大概率是
    /// 壁纸/地图这类连续画面，玻璃要尽量"看穿"，几乎不叠暗化衬底。
    case ultraThin
    /// 标准菜单/列表/卡片/按钮背景——这是最常见的档位，衬底适中，保证文字在
    /// 任意背景上都有稳定对比度。
    case thin
    /// 静态高层级容器：全屏 sheet 背景、App 级别的持久浮层——内容不随手势
    /// 频繁变化，可以用更"实"的玻璃把前景内容的可读性钉死。
    case thick

    var base: Glass {
        switch self {
        case .ultraThin, .thin: return .clear
        case .thick: return .regular
        }
    }

    var defaultDim: Double {
        switch self {
        case .ultraThin: return 0
        case .thin: return 0.45
        case .thick: return 0.85
        }
    }
}


extension View {
    @ViewBuilder
    func dsGlass<S: InsettableShape>(in shape: S,
                                     tier: DSGlassTier = .thin,
                                     interactive: Bool = false,
                                     hairline: Bool = true,
                                     dim: Double? = nil,
                                     tint: Color? = nil) -> some View {
        let resolvedDim = dim ?? tier.defaultDim
        if UIAccessibility.isReduceTransparencyEnabled {
            shape.fill(TokensPalette.surface)
                .overlay {
                    if hairline {
                        shape.strokeBorder(TokensPalette.hairline, lineWidth: TokensHair.border)
                    }
                }
        } else {
            glassEffect(dsGlassMaterial(tier: tier, interactive: interactive, tint: tint), in: shape)
                .background {
                    if resolvedDim > 0 {
                        shape.fill(TokensPalette.glassDim.opacity(resolvedDim))
                    }
                }
                .overlay {
                    if hairline {
                        shape.strokeBorder(TokensPalette.hairline, lineWidth: TokensHair.border)
                    }
                }
        }
    }

    /// Round 17: `tint` 把一个颜色直接注入玻璃材质本身（`Glass.tint(_:)`）——
    /// 折射、反光、模糊都仍由系统渲染，我们只决定这块玻璃偏哪个颜色、偏多浓。
    /// 用于取代过去在玻璃上面手绘一层径向渐变光晕来模拟"主题色氛围"的做法。
    private func dsGlassMaterial(tier: DSGlassTier, interactive: Bool, tint: Color?) -> Glass {
        var base = tier.base
        if let tint { base = base.tint(tint) }
        return interactive ? base.interactive(true) : base
    }

    func dsGlassCapsule(interactive: Bool = false,
                        tier: DSGlassTier = .thin,
                        hairline: Bool = true,
                        dim: Double? = nil,
                        tint: Color? = nil) -> some View {
        dsGlass(in: Capsule(), tier: tier, interactive: interactive, hairline: hairline, dim: dim, tint: tint)
    }

    func dsGlassRounded(_ radius: CGFloat = TokensRadius.large,
                        tier: DSGlassTier = .thin,
                        interactive: Bool = false,
                        hairline: Bool = true,
                        dim: Double? = nil,
                        tint: Color? = nil) -> some View {
        dsGlass(in: RoundedRectangle(cornerRadius: radius, style: .continuous),
                tier: tier, interactive: interactive, hairline: hairline, dim: dim, tint: tint)
    }

    func dsGlassLayer(spacing: CGFloat = TokensSpacing.lg) -> some View {
        GlassEffectContainer(spacing: spacing) { self }
    }
}
