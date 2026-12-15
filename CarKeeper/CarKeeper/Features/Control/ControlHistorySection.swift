import SwiftUI

// MARK: - Round 3 note
//
// Extracted out of `ControlView.swift`'s `historyCard`/`historyRow`/
// `historyStat` plus the former `ControlFit.swift` (which was an
// `extension ControlView` reaching into `ControlView`'s own
// `expandedRuns`/`historyFull`/`filteredRuns`/`cardViewport` just to lay
// out this one card). `historyFilter`/`expandedRuns`/`historyFull` were
// never read by anything else in `ControlView` - a ripgrep across the
// file confirmed every read of all three was inside the code that moved
// here - so this is a genuine, self-contained subview with its own local
// UI state, not a thinly-disguised extension. `ControlView` now just
// instantiates `ControlHistoryCard(runs: store.control.commandHistory)`
// and owns none of this state. `ControlFit.swift` was deleted (its only
// content, the CardFit layout-planning methods, moved into this type's
// private section below).
struct ControlHistoryCard: View {
    let runs: [AppStore.HistoryEntry]

    @State private var historyFilter = "all"
    @State private var expandedRuns: Set<UUID> = []
    @State private var historyFull = false
    @Environment(\.cardViewport) private var cardViewport

    private var filteredRuns: [AppStore.HistoryEntry] {
        switch historyFilter {
        case "ok": return runs.filter { outcome($0) == .confirmedSuccess }
        case "fail": return runs.filter { outcome($0) == .confirmedFailure }
        case "unknown": return runs.filter { outcome($0) == .unconfirmed }
        default: return runs
        }
    }

    private func outcome(_ r: AppStore.HistoryEntry) -> CommandOutcome {
        CommandOutcome(success: r.success, confirmed: r.confirmed)
    }

    private var historyFilterOptions: [(value: String, title: String)] {
        var o: [(value: String, title: String)] = [("all", "全部"), ("ok", "成功"), ("fail", "失败")]
        if runs.contains(where: { !$0.confirmed }) { o.append(("unknown", "未确认")) }
        return o
    }

    private var emptyFilterText: String {
        switch historyFilter {
        case "ok": return "没有成功的指令"
        case "fail": return "没有失败的指令"
        case "unknown": return "没有待确认的指令"
        default: return "没有记录"
        }
    }

    private var successRateText: String {
        guard !runs.isEmpty else { return "—" }
        let ok = runs.filter { $0.success && $0.confirmed }.count
        return String(format: "%.0f%%", Double(ok) / Double(runs.count) * 100)
    }

    private var successRateFraction: Double {
        guard !runs.isEmpty else { return 0 }
        let ok = runs.filter { $0.success && $0.confirmed }.count
        return Double(ok) / Double(runs.count)
    }

    private var successTint: Color {
        switch successRateFraction {
        case 0.85...: return TokensPalette.success
        case 0.5..<0.85: return TokensPalette.warning
        default: return TokensPalette.error
        }
    }

    var body: some View {
        DSExpandGroup(title: "做过什么",
                      trailing: runs.isEmpty ? "还没有" : "\(runs.count) 条",
                      footer: "本机最近 50 条") {
            if runs.isEmpty {
                DSGroupRow(showsSeparator: false) {
                    DSPlaceholder(icon: "list.bullet.clipboard",
                                  title: "还没有指令记录",
                                  message: "还没有指令记录")
                }
            } else {
                DSGroupRow {
                    DSSegmentPicker(options: historyFilterOptions, selection: $historyFilter,
                                    label: "指令筛选")
                }
                DSGroupRow(showsSeparator: false) {
                    // Round 9 redesign: both numbers used to be identical
                    // plain "big number over label" columns - no sense
                    // that one of them is a rate with a good/bad
                    // threshold. Success rate now lives inside a small
                    // gauge ring whose tint itself flags ok/warn/bad, the
                    // same colour language as the ring motif used
                    // elsewhere in this round's redesign.
                    HStack(spacing: TokensSpacing.lg) {
                        historyStat(label: "总指令", value: "\(runs.count)", tint: TokensPalette.primary)
                        Spacer(minLength: 0)
                        VStack(spacing: TokensSpacing.xs) {
                            DSRing(progress: successRateFraction, tint: successTint,
                                   size: 60, lineWidth: 7, gapDegrees: 90, showsTicks: false) {
                                Text(successRateText)
                                    .font(TokensTypo.caption2.weight(.bold))
                                    .foregroundStyle(successTint)
                                    // Round 24 audit: `caption2` is one of the few fonts
                                    // in this app that still rides the *uncapped* system
                                    // Dynamic Type curve (unlike `data`/`metric`/`display`,
                                    // which are all pinned at 1.2x-1.3x) - at the top
                                    // accessibility size it can reach ~3x its base ~11pt,
                                    // i.e. ~34pt, while this ring is a fixed 60pt circle
                                    // with only ~46-52pt of usable diameter at its center.
                                    // "100%" at a 0.7 floor (~24pt) still runs wider than
                                    // that chord, so the old floor wasn't low enough to
                                    // guarantee a fit - lowering it gives real headroom,
                                    // and `lineLimit(1)` stops it from wrapping instead of
                                    // shrinking when space runs out.
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.5)
                            }
                            .accessibilityLabel(Text("成功率"))
                            .accessibilityValue(Text(successRateText))
                            Text("成功率")
                                .font(TokensTypo.caption2)
                                .foregroundStyle(TokensPalette.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, TokensSpacing.xs)
                }

                if filteredRuns.isEmpty {
                    DSGroupRow(showsSeparator: false) {
                        Text(emptyFilterText)
                            .font(TokensTypo.footnote)
                            .foregroundStyle(TokensPalette.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .frame(minHeight: TokensSpacing.row)
                    }
                } else {
                    let plan = historyPlan
                    let shown = plan.keep.map { Array(filteredRuns.prefix($0)) } ?? filteredRuns
                    ForEach(Array(shown.enumerated()), id: \.element.id) { idx, item in
                        DSGroupRow(showsSeparator: idx < shown.count - 1 || plan.hidden > 0) {
                            historyRow(item)
                        }
                    }
                    if plan.hidden > 0 {
                        DSGroupRow(showsSeparator: false) {
                            DSCardMoreRow(rest: plan.hidden, screens: historyScreens, open: false) {
                                withAnimation(TokensMotion.count) { historyFull = true }
                            }
                        }
                    } else if historyFull, filteredRuns.count > 1 {
                        DSGroupRow(showsSeparator: false) {
                            DSCardMoreRow.collapse {
                                withAnimation(TokensMotion.count) { historyFull = false }
                            }
                        }
                    }
                }
            }
        }
    }

    private func historyStat(label: String, value: String, tint: Color) -> some View {
        VStack(spacing: TokensSpacing.xs) {
            Text(value)
                .font(TokensTypo.metric(28))
                .foregroundStyle(tint)
            Text(label)
                .font(TokensTypo.caption2)
                .foregroundStyle(TokensPalette.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private func historyRow(_ item: AppStore.HistoryEntry) -> some View {
        let isOpen = expandedRuns.contains(item.id)
        return Button {
            withAnimation(TokensMotion.value) {
                if isOpen { expandedRuns.remove(item.id) } else { expandedRuns.insert(item.id) }
            }
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: TokensSpacing.md) {
                    StatusDot(cls: item.statusCls)
                    VStack(alignment: .leading, spacing: TokensSpacing.xxs) {
                        Text(item.name)
                            .font(TokensTypo.footnote)
                            .foregroundStyle(TokensPalette.primary)
                        Text(item.startedAt.formatted(date: .omitted, time: .shortened))
                            .font(TokensTypo.caption2)
                            .foregroundStyle(TokensPalette.secondary)
                    }
                    Spacer(minLength: TokensSpacing.sm)
                    Image(safeSymbol: item.iconName, fallback: item.iconName)
                        .font(TokensTypo.caption)
                        .foregroundStyle(item.statusColor)
                }
                if isOpen {
                    VStack(alignment: .leading, spacing: 0) {
                        DSKeyValueRow(key: "开始",
                                      value: item.startedAt.formatted(date: .omitted, time: .standard))
                        DSKeyValueRow(key: "结束",
                                      value: item.finishedAt?.formatted(date: .omitted, time: .standard) ?? "—")
                        DSKeyValueRow(key: "耗时", value: item.durationText)
                        DSKeyValueRow(key: "结果", value: item.resultText,
                                      valueCls: item.statusCls)
                    }
                    .padding(.top, TokensSpacing.sm)
                }
            }
            .frame(minHeight: TokensSpacing.row)
        }
        .buttonStyle(DSRowButtonStyle())
    }

    // MARK: - CardFit layout planning (moved verbatim from the former
    // ControlFit.swift - see file header note)

    private var fitWidth: CGFloat { CardFit.contentWidth(cardViewport) }

    private func historyFitRow(_ item: AppStore.HistoryEntry) -> CardFit.Row {
        var blocks: [CardFit.Block] = [
            .text(item.name, .footnote, cap: nil),
            .gap(TokensSpacing.xxs),
            .text(item.startedAt.formatted(date: .omitted, time: .shortened), .caption2, cap: nil)
        ]
        if expandedRuns.contains(item.id) {
            let rows: [(String, String)] = [
                ("开始", item.startedAt.formatted(date: .omitted, time: .standard)),
                ("结束", item.finishedAt.map { $0.formatted(date: .omitted, time: .standard) } ?? "—"),
                ("耗时", item.durationText),
                ("结果", item.resultText)
            ]
            blocks.append(.gap(TokensSpacing.sm))
            for (i, row) in rows.enumerated() {
                if i > 0 { blocks.append(.gap(TokensSpacing.sm * 2)) }
                blocks.append(.pair(row.0, .footnote, row.1, .footnote, cap: nil))
            }
        }
        return CardFit.Row(blocks, floor: TokensSpacing.row)
    }

    private var historyPlan: CardFit.Plan {
        if historyFull { return .all }
        return CardFit.plan(filteredRuns.map(historyFitRow), width: fitWidth,
                            viewport: cardViewport, reserved: historyChrome)
    }

    private var historyScreens: Double {
        CardFit.verdict(filteredRuns.map(historyFitRow), width: fitWidth,
                        viewport: cardViewport, reserved: historyChrome).screens
    }

    private var historyChrome: CGFloat {
        var h = CardFit.textHeight("做过什么", style: .footnote, width: fitWidth)
        h += TokensSpacing.md + TokensSpacing.md
        h += CardFit.Typo.footnote.lineHeight + TokensSpacing.md * 2
        h += CardFit.Typo.fixed(28).lineHeight + TokensSpacing.xs
            + CardFit.Typo.caption2.lineHeight + TokensSpacing.xs * 2
        h += TokensSpacing.md
        h += TokensSpacing.row
        return h
    }
}
