import SwiftUI

// MARK: - Round 6 addition (requirement B)
//
// Product-level "全车参数" screen: real backend fields that previously had
// no user-facing home at all (see VM.fullTelemetry's header note for the
// exact list and where each one came from). This is NOT a raw dump -
// RawDataSection/DevView already own that job for developers. Every row
// here has a Chinese label, a human value, and is grouped by subsystem.
//
// Wired in as the fourth tab ("参数") of the 车辆 module - see
// HomeSub.vehicleTabs and VehicleView.cards.
//
// MARK: - Round 7 arbitration
//
// Three independent issues confirmed and fixed in this pass:
// 1) This view used to open with its own `DSSectionHeader(title: "全车参数",
//    trailing: "随车况刷新")`, but the StackCard that hosts it already
//    renders a "参数" title via GlassCardHead - two near-duplicate titles
//    stacked on top of each other, unlike every sibling tab (健康/保养)
//    which starts straight at its first real content group. Removed; the
//    "随车况刷新" hint now lives in the trailing explanatory text instead.
// 2) None of the six subsystem groups exposed a trailing status badge even
//    though several rows inside them carry real ok/bad semantics - every
//    other "status grouped by subsystem" screen in the app (ControlHeader
//    Section/HealthDataView/ChargeView) gives the group header a trailing
//    chip. Added via `groupBadge(_:)` below.
// 3) The view had no loading state: `onAppear` kicks off `refresh()`
//    asynchronously while `groups` is still empty, so the user see the
//    empty-state placeholder (with a misleading "重新加载" button) flash
//    before real content arrives, and a silent network failure looks
//    identical to "genuinely no data". Added a `loading`/`errText` state
//    machine matching ChargeView/HealthDataView's existing convention.
struct VehicleTelemetryView: View {
    @Environment(AppStore.self) private var store

    @State private var loading = false
    @State private var errText: String? = nil

    private var groups: [VM.TelemetryGroup] {
        VM.fullTelemetry(store.caches, store.vehicle.car)
    }

    var body: some View {
        Group {
            if store.vehicle.carId.isEmpty {
                GlassCardEmpty(text: "请先绑定车辆", icon: "car")
            } else if loading && groups.isEmpty {
                loadingState
            } else if groups.isEmpty {
                emptyState
            } else {
                content
            }
        }
        .onAppear {
            if store.control.cache == nil { Task { await refresh() } }
        }
    }

    private var loadingState: some View {
        DSLoadingSkeleton(message: "正在读取参数…", heights: [96, 132])
    }

    private var emptyState: some View {
        // Round 18: this used to always render the neutral "list.bullet
        // .rectangle" icon with no `cls`, even when `errText != nil` -
        // the one DSPlaceholder call site in the app that didn't switch
        // to the triangle-icon/`cls: "warn"` failure look every sibling
        // screen (ChargeView/HealthDataView/RawDataSection) uses once a
        // real fetch error is involved. Branching both here brings it in
        // line with that shared convention - see the note above
        // `DSPlaceholder` in DS.swift.
        DSPlaceholder(icon: errText == nil ? "list.bullet.rectangle" : "exclamationmark.triangle",
                      title: errText == nil ? "暂无全车参数" : "读取失败",
                      message: errText ?? "车辆上线后显示钥匙、高压、踏板等参数。",
                      actionTitle: "重新加载",
                      cls: errText == nil ? "na" : "warn") { Task { await refresh() } }
    }

    private var content: some View {
        // Round 36: 32pt between groups was the bare minimum for a plain
        // text list; a page whose whole job is holding this much reading
        // load benefits from more air between groups than that floor, and
        // a group actually carrying an anomaly deserves to visually
        // surface rather than rely on its trailing chip text alone to be
        // noticed while scanning past six similarly-styled groups.
        VStack(alignment: .leading, spacing: TokensSpacing.xxl) {
            ForEach(groups) { group in
                let badge = groupBadge(group)
                let flagged = badge.cls == "bad" || badge.cls == "warn"
                DSGroup(title: group.title, trailing: badge.text, trailingCls: badge.cls,
                        footer: group.footer) {
                    ForEach(Array(group.rows.enumerated()), id: \.element.id) { idx, row in
                        DSGroupRow(showsSeparator: idx < group.rows.count - 1) {
                            DSKeyValueRow(key: row.label, value: row.value, valueCls: row.cls,
                                          mono: row.isNumeric)
                        }
                    }
                }
                .padding(flagged ? TokensSpacing.sm : 0)
                .background {
                    if flagged {
                        RoundedRectangle(cornerRadius: TokensRadius.medium, style: .continuous)
                            .fill(TokensPalette.statusColor(badge.cls).opacity(0.05))
                    }
                }
            }
            Text(footerNote)
                .font(TokensTypo.footnote)
                .foregroundStyle(TokensPalette.tertiary)
                .fixedSize(horizontal: false, vertical: true)
            // Round 16 addition: this tab and BatteryDetailView's "电池
            // 详情" segment (充电页) are both "参数/专业层" entry points -
            // this one for whole-vehicle technical fields, that one for
            // battery-cell-level data - but nothing linked them. A plain
            // text pointer (not a tappable jump - see REFACTOR_SUMMARY.md
            // round 16 section for why a real cross-page jump was judged
            // out of scope this round) is the conservative fix.
            Text("电池电芯数据见「充电」页的「电池详情」。")
                .font(TokensTypo.footnote)
                .foregroundStyle(TokensPalette.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .contain)
    }

    /// Round 7 arbitration: per-group trailing status chip, mirroring the
    /// convention `ControlHeaderSection`/`HealthDataView`/`ChargeView`
    /// already use for "subsystem grouped by status" cards.
    private func groupBadge(_ group: VM.TelemetryGroup) -> (text: String?, cls: String) {
        let bad = group.rows.filter { $0.cls == "bad" }.count
        let warn = group.rows.filter { $0.cls == "warn" }.count
        if bad > 0 { return ("\(bad) 项异常", "bad") }
        if warn > 0 { return ("\(warn) 项提醒", "warn") }
        if group.rows.contains(where: { $0.cls == "ok" }) { return ("正常", "ok") }
        return (nil, "na")
    }

    private var footerNote: String {
        let refreshNote = store.cacheTime("control") != nil ? "随车况刷新。" : ""
        return refreshNote + "以上参数来自最近一次上报，完整原始数据见「我的 → 诊断」。"
    }

    private func refresh() async {
        loading = true
        errText = nil
        let gen = store.currentGeneration
        if let ctrl = try? await APIClient.shared.getControl(carId: store.vehicle.carId) {
            store.saveCache(["control": ctrl], generation: gen)
        } else {
            errText = "网络异常，请稍后重试"
            TokensHaptic.warning()
        }
        loading = false
    }
}
