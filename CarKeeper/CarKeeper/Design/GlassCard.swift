import SwiftUI

struct GlassCard<Content: View>: View {
    var accent: Color = TokensPalette.accent
    var accentWash: Double = 0.16
    @ViewBuilder var content: Content
    @Environment(\.colorScheme) private var colorScheme

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: StackSpec.Card.radius, style: .continuous)
    }

    var body: some View {
        content
            .padding(.horizontal, StackSpec.Card.padH)
            .padding(.top, StackSpec.Card.padTop)
            .padding(.bottom, StackSpec.Card.padBottom)
            .frame(maxWidth: .infinity, alignment: .leading)
            // Round 17: 这是全项目复用密度最高的卡片容器（StackCard.render/
            // ArcStack 间接复用，几十个页面共用这一套外壳）。Round 8 在真玻璃
            // 之上叠了「手绘径向光晕模拟主题色氛围」+「手绘描边模拟玻璃顶部
            // 高光」两层装饰——那是在 Liquid Glass 真材质到位之前，用几何图形
            // 去模仿玻璃的视觉痕迹。玻璃本身已经在做真实的折射/反光/模糊，
            // 再叠一层手绘高光是在和材质本身抢戏，而且是「全项目唯一的手绘
            // 高光描边」，视觉语言上也和其余真玻璃组件不统一。
            // Round 17 把这两层都收掉，改为把 accent 经 `accentWash` 折算成
            // 透明度后直接注入 `Glass.tint(_:)`——颜色氛围仍然保留，但折射/
            // 反光的渲染完全交给系统，不再手绘模拟。`hairline` 则直接交给
            // `dsGlass` 自己画（之前 `hairline: false` + 外面再手动叠一层
            // 完全等价的 `strokeBorder`，是重复代码，现在去掉重复）。
            .dsGlass(in: shape, tier: .thin, hairline: true, tint: accent.opacity(accentWash))
            // Round 17: 把卡片外壳声明成同心圆角的"容器形状"。这一行本身不
            // 改变卡片的任何现有视觉——只有当卡片内容里某个子视图显式用
            // `.rect(corners: .concentric(...))` 时，它才会向上找到这个
            // 声明，用卡片的真实圆角 + 自己与卡片边缘的间距算出"视觉同心"
            // 的内圈圆角；不采用该新形状的子视图完全不受影响。
            .containerShape(.rect(cornerRadius: StackSpec.Card.radius, style: .continuous))
            .clipShape(shape)
            // Round 13 曾经给深色模式配了一层「冷色光晕」替代阴影，因为纯黑
            // 阴影在近黑画布上不可见。Round 17 的判断：深色模式下真玻璃材质
            // 自己的折射/反光已经能把卡片从画布上「拎」出来，再叠一层人工光晕
            // 是重复劳动，收掉。浅色模式下画布本身发亮、玻璃折射造成的明暗差
            // 不够明显，这层柔和阴影仍是唯一的离板感来源，继续保留。
            .shadow(color: colorScheme == .dark ? .clear : TokensShadow.cardColor,
                   radius: TokensShadow.cardRadius, x: 0, y: TokensShadow.cardY)
            .accessibilityElement(children: .contain)
    }
}

struct GlassCardHead: View {
    let title: String
    var value: String? = nil
    var cls: String = "na"
    var at: Date? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: TokensSpacing.sm) {
            Text(title)
                .font(TokensTypo.fixed(13))
                .tracking(TokensTracking.label)
                .foregroundStyle(TokensInk.secondary)
                .textCase(.uppercase)
            Spacer(minLength: TokensSpacing.sm)
            if let value {
                Text(value)
                    .font(TokensTypo.dataSmall)
                    .foregroundStyle(TokensPalette.statusColor(cls))
            }
            if let at {
                Text(at.formatted(date: .omitted, time: .shortened))
                    .font(TokensTypo.micro)
                    .foregroundStyle(TokensInk.tertiary)
            }
        }
    }
}


struct GlassCardEmpty: View {
    let text: String
    var icon: String = "tray"

    var body: some View {
        HStack(spacing: TokensSpacing.sm) {
            Image(safeSymbol: icon, fallback: icon)
                .font(TokensTypo.footnote)
                .foregroundStyle(TokensInk.tertiary)
                .accessibilityHidden(true)
            Text(text)
                .font(TokensTypo.footnote)
                .foregroundStyle(TokensInk.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, TokensSpacing.xs)
    }
}
