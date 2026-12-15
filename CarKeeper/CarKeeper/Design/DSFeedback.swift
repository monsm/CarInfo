import SwiftUI
import UIKit

// Round 35 split: feedback / empty / loading states - the fourth slice of
// the former DS.swift (see DSContainers.swift's header for why this file
// exists). No signatures changed, only file location.

struct DSNotice: View {
    enum Kind { case info, warning, error, success
        var cls: String {
            switch self {
            case .info: return "acc"
            case .warning: return "warn"
            case .error: return "bad"
            case .success: return "ok"
            }
        }
        var icon: String {
            switch self {
            case .info: return "info.circle.fill"
            case .warning: return "exclamationmark.triangle.fill"
            case .error: return "xmark.octagon.fill"
            case .success: return "checkmark.circle.fill"
            }
        }
    }

    var kind: Kind
    var text: String
    var action: (title: String, run: () -> Void)? = nil

    var body: some View {
        HStack(spacing: TokensSpacing.sm) {
            Image(safeSymbol: kind.icon, fallback: "info.circle.fill")
                .font(TokensTypo.fixed(15))
                .foregroundStyle(TokensPalette.statusColor(kind.cls))
                .accessibilityHidden(true)
            Text(text)
                .font(TokensTypo.footnote)
                .foregroundStyle(TokensPalette.primary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: TokensSpacing.sm)
            if let action {
                Button(action.title, action: action.run)
                    .font(TokensTypo.footnote.weight(.semibold))
                    .foregroundStyle(TokensPalette.ambient)
                    .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, TokensSpacing.md)
        .padding(.vertical, TokensSpacing.sm)
        .background(RoundedRectangle(cornerRadius: TokensRadius.small, style: .continuous)
            .fill(TokensPalette.panel))
        .accessibilityElement(children: .combine)
    }
}


// Round 18 audit: this is now the single shared surface for every
// "page/section failed to load" state in the app (ChargeView/HealthDataView/
// RawDataSection/VehicleTelemetryView/MessagesSection/VehicleView all route
// through it). Auditing those call sites turned up one real convention,
// already followed almost everywhere except one call site (fixed this
// round in VehicleTelemetryView): `cls: "warn"` + `icon: "exclamationmark
// .triangle"` for a *retryable read/fetch failure* - something on our side
// (network, parsing, a stale cache) kept data from showing, not something
// wrong with the car. `cls: "bad"` is reserved for a confirmed negative
// fact about the vehicle itself (a fault code, an active alarm, a command
// that genuinely failed) and is rendered elsewhere (DSChip/DSKeyValueRow),
// never through this placeholder's failure branch. A third, deliberately
// lighter case - "there's nothing here yet because you haven't done the
// thing that produces it" (no car bound, no check run yet) - uses `cls:
// "na"` (the default) with its own distinct icon, not the triangle, so it
// never reads as a failure at all; that is round 14's empty-state
// language and is intentionally left as-is here. A fourth case - the user
// mistyped something themselves (wrong PIN) - is deliberately NOT routed
// through this component: see `PINKeypadView`'s shake + dot-color flip,
// which stays inline and wordless because a self-correctable typo doesn't
// warrant a full-screen takeover with a triangle icon and a paragraph of
// text.
struct DSPlaceholder: View {
    var icon: String
    var title: String
    var message: String? = nil
    var actionTitle: String? = nil
    var cls: String = "na"
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: TokensSpacing.md) {
            Image(safeSymbol: icon, fallback: "questionmark.circle")
                .font(TokensTypo.fixed(40, weight: .light))
                .foregroundStyle(cls == "na" ? TokensPalette.tertiary : TokensPalette.statusColor(cls))
                .accessibilityHidden(true)
            Text(title)
                .font(TokensTypo.headline)
                .foregroundStyle(TokensPalette.primary)
                .multilineTextAlignment(.center)
            if let message {
                Text(message)
                    .font(TokensTypo.footnote)
                    .foregroundStyle(TokensPalette.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(DSSecondaryButtonStyle())
                    .frame(maxWidth: 220)
            }
        }
        .padding(.vertical, TokensSpacing.xxxl)
        .padding(.horizontal, TokensSpacing.xl)
        .frame(maxWidth: .infinity)
    }
}

struct DSSkeleton: View {
    var height: CGFloat = 16
    var width: CGFloat? = nil

    var body: some View {
        RoundedRectangle(cornerRadius: TokensRadius.small, style: .continuous)
            .fill(TokensPalette.fillSubtle)
            .frame(width: width, height: height)
            .accessibilityHidden(true)
    }
}

struct DSLoadingSkeleton: View {
    var message: String = "加载中…"
    var heights: [CGFloat]
    var label: String? = nil

    var body: some View {
        if let label {
            stack.accessibilityLabel(Text(label))
        } else {
            stack
        }
    }

    private var stack: some View {
        VStack(alignment: .leading, spacing: TokensSpacing.md) {
            HStack(spacing: TokensSpacing.sm) {
                ProgressView().controlSize(.small)
                Text(message)
                    .font(TokensTypo.footnote)
                    .foregroundStyle(TokensPalette.secondary)
            }
            ForEach(Array(heights.enumerated()), id: \.offset) { _, h in
                DSSkeleton(height: h)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
