import SwiftUI
import UIKit

// Round 35 split: surface/container primitives - cards, dividers, groups,
// and the expandable section shell. DS.swift had grown to 876 lines holding
// 25 unrelated primitives (see DESIGN-SPEC.md §七's file-responsibility
// table, which this file brings DS.swift back in line with); this is the
// "container" slice. No signatures changed, only file location - every
// existing call site keeps compiling unchanged.

struct DSCard<Content: View>: View {
    var padding: CGFloat
    var radius: CGFloat
    var content: () -> Content

    init(padding: CGFloat = TokensSpacing.md,
         radius: CGFloat = TokensRadius.medium,
         @ViewBuilder content: @escaping () -> Content) {
        self.padding = padding
        self.radius = radius
        self.content = content
    }

    var body: some View {
        content().dsSurface(padding: padding, radius: radius)
    }
}

struct DSDivider: View {
    var inset: CGFloat = 0
    var body: some View {
        Rectangle()
            .fill(TokensPalette.hairline)
            .frame(height: TokensHair.line)
            .padding(.leading, inset)
    }
}

struct DSSeparator: View {
    var inset: CGFloat = TokensHair.inset
    var body: some View {
        DSDivider(inset: inset)
    }
}


struct DSGroup<Content: View>: View {
    var title: String? = nil
    var trailing: String? = nil
    var trailingCls: String = "na"
    var footer: String? = nil
    var onTrailingTap: (() -> Void)? = nil
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let title {
                DSSectionHeader(title: title, trailing: trailing,
                                trailingCls: trailingCls, action: onTrailingTap)
            }
            VStack(spacing: 0) { content() }
                .clipShape(RoundedRectangle(cornerRadius: TokensRadius.medium, style: .continuous))
            if let footer {
                Text(footer)
                    .font(TokensTypo.footnote)
                    .foregroundStyle(TokensPalette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, TokensSpacing.sm)
            }
        }
    }
}

struct DSGroupRow<Content: View>: View {
    var showsSeparator: Bool = true
    var separatorInset: CGFloat = 0
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            content()
                .padding(.horizontal, TokensSpacing.md)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(minHeight: TokensSpacing.row)
            if showsSeparator { DSSeparator(inset: separatorInset) }
        }
    }
}


struct DSExpandGroup<Content: View>: View {
    var title: String
    var trailing: String? = nil
    var trailingCls: String = "na"
    var footer: String? = nil
    var initiallyExpanded: Bool = false
    var panel: Bool = true
    @ViewBuilder var content: () -> Content

    @State private var expanded: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(title: String,
         trailing: String? = nil,
         trailingCls: String = "na",
         footer: String? = nil,
         initiallyExpanded: Bool = false,
         panel: Bool = true,
         @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.trailing = trailing
        self.trailingCls = trailingCls
        self.footer = footer
        self.initiallyExpanded = initiallyExpanded
        self.panel = panel
        self.content = content
        _expanded = State(initialValue: initiallyExpanded)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                TokensHaptic.select()
                withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : TokensMotion.value) { expanded.toggle() }
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: TokensSpacing.sm) {
                    Text(title.uppercased())
                        .font(TokensTypo.fixed(13))
                        .tracking(TokensTracking.label)
                        .foregroundStyle(TokensPalette.secondary)
                    Spacer(minLength: TokensSpacing.sm)
                    if let trailing, !trailing.isEmpty {
                        DSChip(text: trailing, cls: trailingCls)
                    }
                    Image(systemName: "chevron.down")
                        .font(TokensTypo.fixed(11, weight: .semibold))
                        .foregroundStyle(TokensPalette.tertiary)
                        .rotationEffect(.degrees(expanded ? 180 : 0))
                }
                .padding(.bottom, TokensSpacing.sm)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(title))
            .accessibilityValue(Text(expanded ? "已展开" : "已收起"))

            if expanded {
                if panel {
                    VStack(spacing: 0) { content() }
                        .background {
                            RoundedRectangle(cornerRadius: TokensRadius.medium, style: .continuous)
                                .fill(TokensPalette.panel)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: TokensRadius.medium, style: .continuous))
                } else {
                    VStack(spacing: 0) { content() }
                }
            }

            if let footer {
                Text(footer)
                    .font(TokensTypo.footnote)
                    .foregroundStyle(TokensPalette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, TokensSpacing.sm)
            }
        }
    }
}

struct DSSection<Content: View>: View {
    private let inner: DSExpandGroup<Content>

    init(title: String,
         trailing: String? = nil,
         trailingCls: String = "na",
         footer: String? = nil,
         @ViewBuilder content: @escaping () -> Content) {
        inner = DSExpandGroup(title: title,
                              trailing: trailing,
                              trailingCls: trailingCls,
                              footer: footer,
                              initiallyExpanded: false,
                              panel: false,
                              content: content)
    }

    var body: some View { inner }
}

struct DSSurfaceModifier: ViewModifier {
    var padding: CGFloat
    var radius: CGFloat
    var subtle: Bool

    init(padding: CGFloat, radius: CGFloat, subtle: Bool) {
        self.padding = padding
        self.radius = radius
        self.subtle = subtle
    }

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            // Round 17: 把这层面板声明成同心圆角容器，和 GlassCard 的做法一致——
            // 面板内部如果有子视图用 `.rect(corners: .concentric(...))`，会
            // 向上找到这个声明算出跟面板真实圆角对齐的内圈角；没有子视图采用
            // 新形状时，这一行不改变任何现有视觉。
            .containerShape(.rect(cornerRadius: radius, style: .continuous))
            .background {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(subtle ? TokensPalette.fillSubtle : TokensPalette.panel)
            }
    }
}

extension View {
    func dsSurface(padding: CGFloat = TokensSpacing.md,
                   radius: CGFloat = TokensRadius.medium,
                   subtle: Bool = false) -> some View {
        modifier(DSSurfaceModifier(padding: padding, radius: radius, subtle: subtle))
    }
}
