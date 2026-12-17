import SwiftUI
import Charts


struct ChargeView: View {
    @Environment(AppStore.self) private var store

    @State private var loading = true
    @State private var errText = ""
    @State private var loadTask: Task<Void, Never>? = nil
    @State private var trendPeriod: TrendPeriod = .day
    @State private var chargeTab: ChargeTab = .overview

    enum TrendPeriod: String, CaseIterable, Identifiable {
        case day = "24 小时"
        case week = "7 天"
        case month = "30 天"
        var id: String { rawValue }
        var hours: Double {
            switch self {
            case .day: return 24
            case .week: return 24 * 7
            case .month: return 24 * 30
            }
        }
    }

    // Round 15 addition (surface/professional layering, pass 1): the
    // battery card used to mix the friendly surface layer (verdict, cell
    // health score, alarms) with raw professional data (per-cell voltage/
    // probe bars to 3 decimals, insulation resistance, per-subsystem
    // sampling detail, drive-motor diagnostics) in one unprotected scroll
    // list - this page's flagged top issue. "电池详情" now hosts the
    // professional half via `BatteryDetailView`, mirroring how
    // `VehicleView` mounts `VehicleTelemetryView` under its "参数" segment.
    enum ChargeTab: String, CaseIterable, Identifiable {
        case overview = "概览"
        case detail = "电池详情"
        var id: String { rawValue }
        var title: String { rawValue }
    }

    var body: some View {
        StackPageView(accent: HomeMode.charge.accent, label: "充电", cards: cards)
            .dsPageTitle("充电")
        .accessibilityLabel(Text("充电"))
        .onAppear { loadIfNeeded() }
        .onDisappear { loadTask?.cancel(); loadTask = nil }
        .refreshable { await reload().value }
        .onChange(of: store.vehicle.carId) { _, newId in
            guard !newId.isEmpty else { return }
            reload()
        }
        .overlay(alignment: .center) {
            // Round 25 fix: `loading` turns true again on every pull-to-
            // refresh / vehicle switch, not only on the very first load -
            // see the Round 5 note on `reload()` below. Without the
            // `store.caches["charge"] == nil` guard this spinner used to
            // reappear centered over already-rendered real numbers on every
            // refresh, on top of the native `.refreshable` pull indicator.
            // Now it only shows before any charge data has ever been cached.
            if loading && errText.isEmpty && store.caches["charge"] == nil {
                ProgressView().controlSize(.small)
            } else if !errText.isEmpty {
                DSPlaceholder(icon: "exclamationmark.triangle",
                              title: "充电数据读取失败",
                              message: errText,
                              actionTitle: "重新加载",
                              cls: "warn") { reload() }
            }
        }
    }

    @MainActor
    private var cards: [StackCard] {
        let e = VM.energy(store.caches, store.vehicle.car)
        let b = batteryModel(store.caches)
        let chargeAt = store.cacheTime("charge")
        var out = HomeMode.charge.headCards
        out.append(StackCard(id: "tabs", content: AnyView(
            DSSegmentPicker(options: ChargeTab.allCases.map { (value: $0, title: $0.title) },
                            selection: $chargeTab,
                            // Round 15: distinct label from VehicleView's
                            // "车辆信息分类" picker, same reasoning as that
                            // round-7 arbitration note - two generically
                            // labeled segment pickers would be
                            // indistinguishable to VoiceOver.
                            label: "充电页信息分级"))))
        switch chargeTab {
        case .overview:
            out += [
                StackCard(id: "state", title: "此刻",
                          value: e.chargeText, cls: e.chargeCls,
                          at: chargeAt,
                          content: AnyView(chargeHero(e))),
                StackCard(id: "detail", title: "明细",
                          at: chargeAt,
                          content: AnyView(chargeDetail(b))),
                StackCard(id: "battery", title: "电池",
                          value: e.socKnown ? "\(e.socPct)%" : "--",
                          cls: e.socKnown ? "ok" : "na",
                          at: chargeAt,
                          content: AnyView(batterySection(b))),
                StackCard(id: "trend", title: "趋势", value: "车端采样",
                          at: chargeAt,
                          content: AnyView(trendSection(e))),
                StackCard(id: "plan", title: "长途",
                          content: AnyView(DestinationCalculatorSection()))
            ]
        case .detail:
            out.append(StackCard(id: "battery-detail", title: "电池详情",
                                 at: chargeAt,
                                 content: AnyView(BatteryDetailView())))
        }
        return out
    }


    private func hasEnergyLine(_ e: EnergyModel) -> Bool {
        if e.range != "--" { return true }
        if let ttf = e.timeToFull, ttf != "--" { return true }
        if let tte = e.timeToEmpty, tte != "--" { return true }
        return false
    }

    // Round 9 redesign: the hero was a thin capsule bar (DSLightBar) with
    // a battery-flavored gradient - still legible as "a progress bar",
    // not as a battery. Replaced with a large SOC% readout above an
    // actual battery silhouette (`DSBatteryGauge`): a shelled, segmented,
    // glow-filled shape with a protruding electrode nub, so the page's
    // single most-checked number sits inside a form that reads as the
    // thing it represents.
    private func chargeHero(_ e: EnergyModel) -> some View {
        let tint = e.socKnown ? TokensPalette.socTint(e.socPct) : TokensPalette.secondary
        let fraction = e.socKnown ? max(0, min(1, Double(e.socPct) / 100.0)) : 0
        let power = chargePowerText

        return VStack(alignment: .leading, spacing: 0) {
            if !e.socWarn.isEmpty {
                Text(e.socWarn)
                    .font(TokensTypo.footnote)
                    .foregroundStyle(TokensPalette.statusColor(e.socCls))
                    .padding(.bottom, TokensSpacing.sm)
            }

            HStack(alignment: .firstTextBaseline, spacing: TokensSpacing.xs) {
                Text(e.socKnown ? "\(e.socPct)" : "--")
                    .font(TokensTypo.display(64, weight: .semibold))
                    .foregroundStyle(tint)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                if e.socKnown { Text("%").font(TokensTypo.metric(26)).foregroundStyle(TokensPalette.secondary) }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(Text("电量"))
            .accessibilityValue(Text(e.socKnown ? "\(e.socPct)%" : "电量未上报"))

            DSBatteryGauge(progress: fraction, tint: tint)
                .padding(.top, TokensSpacing.md)
                .accessibilityHidden(true)

            if hasEnergyLine(e) {
                HStack(alignment: .firstTextBaseline, spacing: TokensSpacing.sm) {
                    if e.range != "--" {
                        Text("续航 \(e.range) km")
                            .font(TokensTypo.footnote)
                            .foregroundStyle(TokensPalette.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: TokensSpacing.sm)
                    if let ttf = e.timeToFull, ttf != "--" {
                        Text("预计充满 \(ttf)")
                            .font(TokensTypo.footnote)
                            .foregroundStyle(TokensPalette.secondary)
                            .lineLimit(1)
                    } else if let tte = e.timeToEmpty, tte != "--" {
                        Text("可行驶 \(tte)")
                            .font(TokensTypo.footnote)
                            .foregroundStyle(TokensPalette.secondary)
                            .lineLimit(1)
                    }
                }
                // Round 24 audit: footnote is uncapped Dynamic Type, and this
                // row packs two Chinese-plus-digits strings side by side with
                // only a collapsible Spacer between them - at the top
                // accessibility size on an SE-width screen the pair's combined
                // unwrapped width can exceed the available row width. Neither
                // string carries any information the SOC%/battery gauge above
                // doesn't already convey more prominently, so tail-truncating
                // with lineLimit(1) (rather than letting them wrap to two
                // lines and visually fight each other) is an acceptable,
                // non-structural fallback here.
                .padding(.top, TokensSpacing.lg)
            }

            DSStatStrip(items: [
                .init("充电功率", power),
                .init("电池温度", e.battTemp),
                .init("电压 / 电流", e.volt, second: e.amp == "--" ? nil : e.amp)
            ])
            .padding(.top, TokensSpacing.xl)
            .overlay(alignment: .top) { DSDivider() }
            .overlay(alignment: .bottom) { DSDivider() }
        }
        .accessibilityElement(children: .contain)
    }

    private var chargePowerText: String {
        guard let p = VM.chargePowerKW(ciVal(store.caches, "charge"), ciVal(store.caches, "control")),
              p > 0.1 else { return "--" }
        return String(format: "%.1f kW", p)
    }

    // Round 23: this used to be a private copy of exactly the same
    // <20/<40/else red-amber-green rule `HomeModeHead.socTint` also
    // hand-wrote, while `EnergyModel.socCls` (consumed by
    // `MapSpineReadouts`' SOC ring and by `e.socWarn`'s text color
    // right above in this same function) used a different, looser
    // 15%-cutoff two-tier rule - see `TokensPalette.socCls`'s doc
    // comment. Both private copies are now gone in favor of that one
    // shared rule; call sites below updated to `TokensPalette.socTint`.


    private func chargeDetail(_ b: BatteryModel) -> some View {
        let c = b.charging
        let cls = c.cls.isEmpty ? "na" : c.cls
        // Round 36 redesign: this card already lives inside DSSection's own
        // collapse (expanded on tap, not shown by default), so a second,
        // nested fold here would make the user tap twice to see a handful
        // of reservation fields - the real remaining problem isn't "too
        // much shown at once", it's that the up to 9 rows read as one
        // undifferentiated wall once expanded. Splitting them into "this
        // charge" (what's happening right now) and "预约" (scheduling,
        // a distinct topic) with a light sub-label and extra gap between
        // gives the expanded content its own internal rhythm instead of
        // one flat list.
        var nowRows: [Row] = []
        let sessionPrefix = c.cls == "ok" ? "" : "上次充电·"
        if c.power != "--" { nowRows.append(Row("充电功率", c.power)) }
        if c.durMin != "--" { nowRows.append(Row("\(sessionPrefix)已充时长", "\(c.durMin) 分钟")) }
        if c.start != "--" { nowRows.append(Row("\(sessionPrefix)开始", c.start)) }
        if c.end != "--" { nowRows.append(Row("\(sessionPrefix)结束", c.end)) }
        if c.powerLine != "--" { nowRows.append(Row("电源线路", c.powerLine)) }
        if c.heating != "--" { nowRows.append(Row("电池加热", c.heating)) }
        var reservationRows: [Row] = []
        // Round 8 addition (information-completeness audit): real field
        // (`reservationBatteryHeatingStatus`) modeled this round - whether
        // a scheduled battery pre-heat is armed, distinct from "电池加热"
        // above (current heating state) and "预约充电" below (charge
        // reservation). Never shown anywhere before this pass.
        if c.heatReservation != "--" { reservationRows.append(Row("预约加热", c.heatReservation)) }
        if c.reservation != "--" { reservationRows.append(Row("预约充电", c.reservation)) }
        if c.reserveTime != "--" { reservationRows.append(Row("预约用车", c.reserveTime)) }
        let rows = nowRows + reservationRows

        return DSSection(title: "充电", trailing: c.text, trailingCls: cls,
                         footer: c.cls == "ok" ? "锁屏后无法在后台监控充电，请保持屏幕常亮" : nil) {
            if rows.isEmpty {
                DSGroupRow(showsSeparator: false) {
                    Text("充电状态未上报")
                        .font(TokensTypo.footnote)
                        .foregroundStyle(TokensPalette.secondary)
                }
            } else {
                ForEach(Array(nowRows.enumerated()), id: \.offset) { idx, r in
                    DSGroupRow(showsSeparator: idx < nowRows.count - 1 || !reservationRows.isEmpty) {
                        DSKeyValueRow(key: r.k, value: r.v)
                    }
                }
                if !reservationRows.isEmpty {
                    Text("预约")
                        .font(TokensTypo.fixed(11).weight(.medium))
                        .foregroundStyle(TokensPalette.tertiary)
                        .padding(.top, TokensSpacing.md)
                        .padding(.horizontal, TokensSpacing.md)
                        .padding(.bottom, TokensSpacing.xxs)
                    ForEach(Array(reservationRows.enumerated()), id: \.offset) { idx, r in
                        DSGroupRow(showsSeparator: idx < reservationRows.count - 1) {
                            DSKeyValueRow(key: r.k, value: r.v)
                        }
                    }
                }
            }
        }
    }

    private struct Row { let k: String; let v: String
        init(_ k: String, _ v: String) { self.k = k; self.v = v }
    }


    @ViewBuilder
    private func batterySection(_ b: BatteryModel) -> some View {
        verdict()
        healthSummary(b)
        alarms(b)
    }

    @ViewBuilder
    private func verdict() -> some View {
        if let batt = AN.summarize(store.caches, store.vehicle.car).domains.first(where: { $0.key == "battery" }),
           !batt.reasons.isEmpty {
            DSSection(title: "电池结论", trailing: batt.title, trailingCls: batt.cls) {
                ForEach(Array(batt.reasons.enumerated()), id: \.offset) { idx, r in
                    DSGroupRow(showsSeparator: idx < batt.reasons.count - 1) {
                        HStack(alignment: .top, spacing: TokensSpacing.sm) {
                            StatusDot(cls: r.cls)
                            Text(r.t)
                                .font(TokensTypo.footnote)
                                .foregroundStyle(TokensPalette.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func healthSummary(_ b: BatteryModel) -> some View {
        // Round 15 change: the raw per-cell voltage / temperature-probe
        // bar charts that used to sit in this same section moved to
        // `BatteryDetailView` (mounted under the new "电池详情" segment -
        // see `cards` above). This keeps only the round-11 cell-health
        // score: it is already consumer-legible (0-100 + grade + a
        // multi-day trend) and answers the same "is my battery OK?"
        // question `verdict()`/`alarms()` answer, unlike the 3-decimal
        // voltage bars, which are precision data almost nobody reads as
        // their first check. Moving the charts out does not remove any
        // data - `BatteryDetailView` renders the identical bars from the
        // same `b.cellStats`/`b.probeStats` - it only stops the already-
        // friendly score from sitting in the same list as them.
        let score = b.cellStats.flatMap { AN.cellConsistencyScore($0.bars) }
        if let score {
            DSSection(title: "电芯健康",
                      trailing: b.cellStats.map { "\($0.count) 节采样" },
                      trailingCls: "ok") {
                DSGroupRow(showsSeparator: false) {
                    healthScoreRow(score)
                }
            }
        }
    }

    // Round 11 addition: the consumer-legible counterpart to the raw
    // voltage bar chart (now in `BatteryDetailView`) - a 0-100 score +
    // grade, with a multi-day trend once `CellHealthHistoryStore` has
    // accumulated ≥2 points.
    private func healthScoreRow(_ s: CellConsistencyScore) -> some View {
        VStack(alignment: .leading, spacing: TokensSpacing.sm) {
            DSSectionHeader(title: "电芯健康评分")
            HStack(alignment: .firstTextBaseline, spacing: TokensSpacing.sm) {
                Text("\(s.score)")
                    .font(TokensTypo.digits(34))
                    .foregroundStyle(TokensPalette.statusColor(s.cls))
                DSChip(text: s.grade, cls: s.cls)
                Spacer(minLength: 0)
                Text(String(format: "离散系数 %.2f%%", s.cvPercent))
                    .font(TokensTypo.caption)
                    .foregroundStyle(TokensPalette.tertiary)
            }
            if s.watchCount > 0 {
                Text("\(s.watchCount) / \(s.sampleCount) 节电芯电压偏离均值超过 2 倍标准差，建议留意")
                    .font(TokensTypo.footnote)
                    .foregroundStyle(TokensPalette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            cellHealthTrend
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("电芯健康评分 \(s.score) 分，\(s.grade)"))
    }

    @ViewBuilder
    private var cellHealthTrend: some View {
        let points = CellHealthHistoryStore.shared.series(days: 7)
            .map { DSTrendChart.Point(t: $0.t, v: $0.v) }
        if points.count >= 2 {
            DSTrendChart(points: points, unit: "分", tint: TokensPalette.success,
                         height: 96, yDomain: 0...100,
                         valueText: { String(format: "%.0f", $0) })
        } else {
            // Round 14: CellHealthHistoryStore records at most one point
            // every 20 minutes (Services/CellHealthHistoryStore.swift's
            // `interval`). A "meaningful" trend is defined here as 24h of
            // coverage - the shortest window a user would actually judge
            // a health trend over - so the target is 24*60/20 = 72
            // points, not the literal `>= 2` above (that only gates
            // whether the line chart can draw a segment at all).
            let targetPoints = 72.0
            DSTrendEmpty(icon: "waveform.path.ecg", title: "正在积累趋势",
                         message: "每个完整采样记一点，几天后显示健康走势。",
                         progress: min(1, Double(points.count) / targetPoints))
        }
    }

    @ViewBuilder
    private func alarms(_ b: BatteryModel) -> some View {
        if !b.alarms.isEmpty {
            DSSection(title: "电池告警", trailing: "共 \(b.alarms.count) 项", trailingCls: "bad") {
                ForEach(Array(b.alarms.enumerated()), id: \.offset) { idx, a in
                    DSGroupRow(showsSeparator: idx < b.alarms.count - 1) {
                        HStack(spacing: TokensSpacing.sm) {
                            StatusDot(cls: "bad")
                            Text(a)
                                .font(TokensTypo.footnote)
                                .foregroundStyle(TokensPalette.primary)
                            Spacer(minLength: TokensSpacing.sm)
                            Text("触发")
                                .font(TokensTypo.footnote.weight(.bold))
                                .foregroundStyle(TokensPalette.error)
                        }
                    }
                }
            }
        }
    }


    @ViewBuilder
    private func trendSection(_ e: EnergyModel) -> some View {
        let socPoints = HistoryStore.shared.socSeries(hours: trendPeriod.hours)
            .map { DSTrendChart.Point(t: $0.t, v: $0.v) }
        let powerPoints = HistoryStore.shared.powerSeries(hours: trendPeriod.hours)
            .map { DSTrendChart.Point(t: $0.t, v: $0.v) }
        let socMinutes = Int(HistoryStore.socInterval / 60)
        let powerMinutes = Int(HistoryStore.powerInterval / 60)

        // Round 36: the two trend charts used to sit back-to-back inside
        // the same VStack with only TokensSpacing.lg (24pt) between them
        // and no container of their own - two independently meaningful
        // charts (SOC vs. charge power) read as one chart's upper/lower
        // half rather than two separate things. Each now gets its own
        // DSCard, with the gap between them widened to xl (32pt) so the
        // grouping boundary is unambiguous even before reading either
        // chart's title.
        VStack(alignment: .leading, spacing: TokensSpacing.xl) {
            DSSegmentPicker(options: TrendPeriod.allCases.map { (value: $0, title: $0.rawValue) },
                            selection: $trendPeriod,
                            label: "趋势周期")

            DSCard {
            VStack(alignment: .leading, spacing: TokensSpacing.sm) {
                HStack(alignment: .firstTextBaseline) {
                    Text("SOC")
                        .font(TokensTypo.subheadline.weight(.semibold))
                        .foregroundStyle(TokensPalette.primary)
                    Spacer(minLength: TokensSpacing.sm)
                    Text(e.socKnown ? "当前 \(e.socPct)%" : "当前电量未上报")
                        .font(TokensTypo.digits(13))
                        .foregroundStyle(TokensPalette.secondary)
                }
                if socPoints.count >= 2 {
                    DSTrendChart(points: socPoints,
                                 unit: "%",
                                 tint: e.socKnown ? TokensPalette.socTint(e.socPct) : TokensPalette.secondary,
                                 yDomain: 0...100,
                                 valueText: { String(format: "%.0f", $0) })
                } else {
                    // Round 14: HistoryStore records a SOC point at most
                    // every 5 minutes (Services/HistoryStore.swift's
                    // `socInterval`). 24h of coverage - the shortest
                    // window that reads as "a trend" rather than "a
                    // couple of dots" - is 24*60/5 = 288 points. That is
                    // the denominator below, not the literal `>= 2`
                    // above (which only gates whether the chart can draw
                    // a line segment at all).
                    let targetPoints = 288.0
                    DSTrendEmpty(icon: "chart.xyaxis.line",
                                 title: "正在积累数据",
                                 message: "每 \(socMinutes) 分钟记一个点，已 \(socPoints.count) 个点。",
                                 progress: min(1, Double(socPoints.count) / targetPoints))
                }
            }
            }

            DSCard {
            VStack(alignment: .leading, spacing: TokensSpacing.sm) {
                HStack(alignment: .firstTextBaseline) {
                    Text("充电功率")
                        .font(TokensTypo.subheadline.weight(.semibold))
                        .foregroundStyle(TokensPalette.primary)
                    Spacer(minLength: TokensSpacing.sm)
                    Text(chargePowerText)
                        .font(TokensTypo.digits(13))
                        .foregroundStyle(TokensPalette.info)
                }
                if powerPoints.count >= 2 {
                    DSTrendChart(points: powerPoints,
                                 unit: "kW",
                                 tint: TokensPalette.info,
                                 height: 132,
                                 valueText: { String(format: "%.0f", $0) })
                } else {
                    // Round 14: deliberately NOT given a `progress` ring.
                    // HistoryStore's power points (`powerInterval` = 60s)
                    // only get recorded while `charging` is true - unlike
                    // SOC/cell-health/tyre points, which accumulate on a
                    // fixed wall-clock cadence regardless of car state,
                    // there is no "24h of coverage" to aim for here: a
                    // charge session's real duration isn't knowable in
                    // advance, and nothing else in this codebase records
                    // a verified typical session length to borrow as a
                    // target. Fabricating one would be a fake percentage,
                    // so this stays text + a plain (still gently
                    // fade-in-animated) icon, no ring.
                    DSTrendEmpty(icon: "bolt",
                                 title: "还没有充电曲线",
                                 message: "只在充电中记点，每 \(powerMinutes) 分钟一个。已 \(powerPoints.count) 个点。")
                }
            }
            }
        }
    }


    private func loadIfNeeded() {
        guard !store.vehicle.carId.isEmpty else { loading = false; return }
        guard loadTask == nil || loadTask!.isCancelled else { return }
        loadTask = Task { await load() }
    }

    // Round 5 arbitration：原来"重新加载"按钮、下拉刷新、切换车辆都是直接
    // `Task { await load() }`，既不取消旧任务也不把 loading 重新置为 true——
    // `load()` 本身也只在结束时写 loading = false，从未在开头写 true。结果是
    // 点"重新加载"界面不会出现任何加载态，连续点击还会并发启动多个不会被取消
    // 的请求。改成和 RawDataSection/MessagesSection 一致的 reload() 模式。
    @discardableResult
    private func reload() -> Task<Void, Never> {
        loadTask?.cancel()
        loading = true
        let task = Task { await load() }
        loadTask = task
        return task
    }

    @MainActor
    private func load() async {
        guard !store.vehicle.carId.isEmpty else { loading = false; return }
        loading = true
        do {
            try await store.refreshCharge(recordingMiss: true)
            try await store.refreshControl(recordingMiss: true)
            errText = ""
        } catch {
            errText = error.localizedDescription
            // Round 18: a passive background refresh failing gets the
            // light `.warning()` buzz, not `.error()` - nothing the user
            // did just failed, data simply couldn't be fetched this time.
            TokensHaptic.warning()
        }
        loading = false
    }
}
