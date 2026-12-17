import SwiftUI
import UIKit

// Round 35 split: rows, chips and button styles - the second slice of the
// former DS.swift (see DSContainers.swift's header for why this file
// exists). No signatures changed, only file location.

struct DSKeyValueRow: View {
    var key: String
    var value: String
    var valueCls: String = "na"
    var mono: Bool = true

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: TokensSpacing.md) {
            Text(key)
                .font(TokensTypo.subheadline)
                .foregroundStyle(TokensPalette.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: TokensSpacing.sm)
            Text(value)
                .font(mono ? TokensTypo.dataSmall : TokensTypo.subheadline)
                .foregroundStyle(valueCls == "na"
                                 ? TokensPalette.secondary
                                 : TokensPalette.onColor(TokensPalette.statusColor(valueCls)))
                .multilineTextAlignment(.trailing)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .layoutPriority(1)
        }
        .frame(minHeight: TokensSpacing.row)
        .accessibilityElement(children: .combine)
    }
}

// Round 5 arbitration：MaintenanceMoneyView 的年份筛选胶囊和 MessagesSection 的
// 消息标签筛选胶囊原来各自手写了一套"可选中 Chip"——选中态透明度（0.2 vs
// 0.15）、未选中态底色（Color.clear vs fillSubtle）、点击热区（靠 padding 撑开
// vs 显式 30pt）全都不一样，而且都明显小于 44pt 的最小点按标准。统一成这一个
// 组件，两处复用，视觉规格取 MessagesSection 原来的（更完整，未选中态有底色）。
struct DSFilterChip: View {
    var title: String
    var selected: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(TokensTypo.footnote.weight(selected ? .semibold : .regular))
                .foregroundStyle(selected ? TokensPalette.ambient : TokensPalette.secondary)
                .padding(.horizontal, TokensSpacing.md)
                .frame(height: 30)
                .background(Capsule().fill(selected ? TokensPalette.ambient.opacity(0.15)
                                                     : TokensPalette.fillSubtle))
                .frame(minHeight: TokensSize.tap)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }
}


struct DSSectionHeader: View {
    var title: String = ""
    var trailing: String? = nil
    var trailingCls: String = "na"
    var action: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            if !title.isEmpty {
                Text(title.uppercased())
                    .font(TokensTypo.fixed(13))
                    .tracking(TokensTracking.label)
                    .foregroundStyle(TokensPalette.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    // Round 7 arbitration: zero section headers in the app
                    // carried the `.isHeader` trait, so VoiceOver's Headings
                    // Rotor had nothing to jump to anywhere, including the
                    // dense "参数" screen this round added. This is the
                    // single most-reused header component in the app.
                    .accessibilityAddTraits(.isHeader)
            }
            Spacer(minLength: TokensSpacing.sm)
            if let trailing {
                if let action {
                    Button(trailing, action: action)
                        .font(TokensTypo.footnote)
                        .foregroundStyle(TokensPalette.ambient)
                        .buttonStyle(.plain)
                        .frame(minHeight: TokensSpacing.row)
                        .contentShape(Rectangle())
                } else if trailingCls != "na" {
                    DSChip(text: trailing, cls: trailingCls)
                } else {
                    Text(trailing)
                        .font(TokensTypo.footnote)
                        .foregroundStyle(TokensPalette.tertiary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
        }
        .padding(.bottom, TokensSpacing.sm)
    }
}

struct DSStatStrip: View {
    struct Item: Identifiable {
        var id: String { label }
        var label: String
        var value: String
        var second: String? = nil
        var cls: String = "na"
        var icon: String? = nil
        init(_ label: String, _ value: String, second: String? = nil,
             cls: String = "na", icon: String? = nil) {
            self.label = label
            self.value = value
            self.second = second
            self.cls = cls
            self.icon = icon
        }
    }

    var items: [Item]

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { idx, item in
                if idx > 0 {
                    Rectangle()
                        .fill(TokensPalette.hairline)
                        .frame(width: TokensHair.line)
                        .frame(maxHeight: .infinity)
                }
                VStack(alignment: .leading, spacing: TokensSpacing.xs) {
                    HStack(spacing: TokensSpacing.xs) {
                        if let icon = item.icon {
                            Image(safeSymbol: icon, fallback: "circle")
                                .font(TokensTypo.fixed(10, weight: .semibold))
                        }
                        Text(item.label)
                            .lineLimit(1)
                    }
                    .font(TokensTypo.caption)
                    .foregroundStyle(TokensPalette.secondary)
                    Text(item.value)
                        .font(TokensTypo.data)
                        .foregroundStyle(item.cls == "na" ? TokensPalette.primary : TokensPalette.statusColor(item.cls))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    if let second = item.second {
                        Text(second)
                            .font(TokensTypo.data)
                            .foregroundStyle(item.cls == "na"
                                             ? TokensPalette.primary
                                             : TokensPalette.statusColor(item.cls))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, TokensSpacing.md)
                .padding(.vertical, TokensSpacing.md)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .contain)
    }
}

struct DSChip: View {
    var text: String
    var cls: String = "na"
    var icon: String? = nil

    private var color: Color { TokensPalette.statusColor(cls) }

    var body: some View {
        HStack(spacing: TokensSpacing.sm) {
            if let icon {
                Image(safeSymbol: icon, fallback: "circle.fill")
                    .font(TokensTypo.fixed(10, weight: .semibold))
                    .foregroundStyle(color)
                    .accessibilityHidden(true)
            } else {
                Circle()
                    .fill(color)
                    .frame(width: 6, height: 6)
            }
            Text(text)
                .font(TokensTypo.footnote)
                .foregroundStyle(cls == "na" ? TokensPalette.secondary : color)
                .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }
}



struct DSRow: View {
    var icon: String?
    var title: String
    var subtitle: String? = nil
    var value: String? = nil
    var valueCls: String = "na"
    var showsChevron: Bool = false
    var action: (() -> Void)? = nil

    var body: some View {
        Group {
            if let action {
                Button(action: action) { rowContent }.buttonStyle(DSRowButtonStyle())
            } else {
                rowContent
            }
        }
    }

    private var rowContent: some View {
        HStack(spacing: TokensSpacing.md) {
            rowIcon
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(TokensTypo.body)
                    .foregroundStyle(TokensPalette.primary)
                if let subtitle {
                    Text(subtitle)
                        .font(TokensTypo.footnote)
                        .foregroundStyle(TokensPalette.secondary)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: TokensSpacing.sm)
            if let value {
                Text(value)
                    .font(TokensTypo.data)
                    .foregroundStyle(valueCls == "na" ? TokensPalette.secondary : TokensPalette.statusColor(valueCls))
                    .multilineTextAlignment(.trailing)
            }
            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(TokensTypo.fixed(13, weight: .semibold))
                    .foregroundStyle(TokensPalette.tertiary)
                    .accessibilityHidden(true)
            }
        }
        .frame(minHeight: TokensSpacing.row)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var rowIcon: some View {
        if let icon {
            Image(safeSymbol: icon, fallback: "circle")
                .font(.system(size: TokensSize.icon))
                .foregroundStyle(TokensPalette.ambient)
                .frame(width: TokensSize.iconColumn, alignment: .center)
                .accessibilityHidden(true)
        }
    }
}

struct DSRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? TokensPalette.fillSubtle : Color.clear)
            .animation(TokensMotion.resolved(TokensMotion.press,
                                             reduceMotion: UIAccessibility.isReduceMotionEnabled),
                       value: configuration.isPressed)
    }
}


struct DSPrimaryButtonStyle: ButtonStyle {
    var tint: Color = TokensPalette.ambient
    // Round 5 arbitration：OnboardingView 的"下一步/完成"和 ACStepperView 的
    // "确定"原来各自手写了一套按钮样式（不同字号/高度/圆角），而不是复用这里。
    // 加这个开关只是为了让非全宽场景（如 Onboarding 底部的"下一步"胶囊按钮，
    // 它要和"跳过"文字按钮并排）也能换成这一套统一样式，视觉粗细完全不变。
    var fullWidth: Bool = true

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(TokensTypo.headline)
            .foregroundStyle(TokensPalette.labelOnTint)
            .frame(maxWidth: fullWidth ? .infinity : nil)
            .padding(.horizontal, fullWidth ? 0 : TokensSpacing.xl)
            .padding(.vertical, TokensSpacing.sm)
            .frame(minHeight: TokensSize.button)
            .background(Capsule().fill(tint))
            .opacity(configuration.isPressed ? 0.82 : 1)
            .animation(TokensMotion.resolved(TokensMotion.press,
                                             reduceMotion: UIAccessibility.isReduceMotionEnabled),
                       value: configuration.isPressed)
    }
}

struct DSSecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(TokensTypo.headline)
            .foregroundStyle(TokensInk.primary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, TokensSpacing.sm)
            .frame(minHeight: TokensSize.button)
            .dsGlassCapsule(interactive: true, tier: .thin)
            .animation(TokensMotion.resolved(TokensMotion.press,
                                             reduceMotion: UIAccessibility.isReduceMotionEnabled),
                       value: configuration.isPressed)
    }
}
