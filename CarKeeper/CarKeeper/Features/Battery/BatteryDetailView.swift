import SwiftUI
import Charts

// MARK: - Round 15 addition (surface/professional layering, pass 1)
//
// ChargeView's battery card used to mix the friendly surface layer (SOC,
// range, hero gauge, cell-health score, alarms) with raw professional
// battery data (per-cell voltage/temperature-probe bars to 3 decimals,
// insulation resistance, per-subsystem sampling detail, drive-motor
// diagnostics) in one unprotected scroll list - the densest page in the
// app, flagged as the round-14 review's top, smallest-scope fix. This
// view now owns the professional half; ChargeView's new "电池详情"
// DSSegmentPicker segment mounts it, mirroring how VehicleView's "参数"
// segment mounts VehicleTelemetryView (see that file's header for the
// precedent this copies). Grouping + disclaimer-footer style is copied
// from VehicleTelemetryView rather than reinvented; the bar/trend charts
// themselves are the same Charts.BarMark components ChargeView already
// used - only their position and grouping changed, not their rendering
// or the numbers they draw from BatteryModel.
//
// Data correctness note: every row/number below is produced by the same
// `batteryModel(_:)` / `BatteryModel.cellStats` / `.probeStats` /
// `.subsystems` / `.tempSubs` / `.motors` pipeline ChargeView used before
// this split (see Models/Analysis+Battery.swift) - nothing here was
// recomputed, only relocated out of ChargeView's old `consistency(_:)`,
// `insulation(_:)`, `voltageSampling(_:)` and `motors(_:)` functions.
//
// Explicitly NOT moved here (stayed in ChargeView's overview layer,
// decision explained in that file's `healthSummary(_:)` comment and in
// round 15's REFACTOR_SUMMARY.md entry): the 0-100 cell-health score +
// grade + trend, and the aggregated battery-alarm list. Both already
// read as plain "is my battery OK" answers, unlike everything below.
struct BatteryDetailView: View {
    @Environment(AppStore.self) private var store

    private var battery: BatteryModel { batteryModel(store.caches) }
    private var energy: EnergyModel { VM.energy(store.caches, store.vehicle.car) }

    var body: some View {
        VStack(alignment: .leading, spacing: TokensSpacing.xl) {
            rawConsistency(battery)
            insulation(energy)
            voltageSampling(battery)
            motors(battery)
            Text(footerNote)
                .font(TokensTypo.footnote)
                .foregroundStyle(TokensPalette.tertiary)
                .fixedSize(horizontal: false, vertical: true)
            // Round 16 addition: reciprocal pointer to
            // VehicleTelemetryView's "参数" tab (车辆档案页) - see that
            // file's matching note and REFACTOR_SUMMARY.md round 16
            // section. Both are "参数/专业层" entry points for different
            // subjects (整车 vs 电池), kept as separate views on purpose;
            // this is a plain text pointer, not a tappable jump.
            Text("整车技术参数见「车辆档案」页的「参数」。")
                .font(TokensTypo.footnote)
                .foregroundStyle(TokensPalette.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var footerNote: String {
        "电池诊断原始值，异常判断以「概览」为准。"
    }

    // Round 37: this chart sub-label used to reuse DSSectionHeader
    // verbatim - the exact same uppercased/tracked/.isHeader-tagged
    // component the outer DSSection ("一致性") already renders for
    // itself. Visually and to VoiceOver's Headings Rotor, "一致性" and
    // "单体电压 (V)" read as the same tier of heading, even though one
    // nests inside the other. This is a one-step-down label scoped to
    // this file only - not a shared component, since it is deliberately
    // NOT meant to carry the same semantic weight as a real section
    // header.
    private func chartSubLabel(_ text: String) -> some View {
        Text(text)
            .font(TokensTypo.footnote.weight(.semibold))
            .foregroundStyle(TokensPalette.tertiary)
    }

    // Moved verbatim from ChargeView's old `consistency(_:)`, minus the
    // round-11 health-score group (that stayed in ChargeView's overview
    // layer as `healthSummary(_:)` - see this file's header note).
    @ViewBuilder
    private func rawConsistency(_ b: BatteryModel) -> some View {
        let cellLabel = b.cellStats.map { "\($0.count) 节采样" } ?? "未上报"
        DSSection(title: "一致性", trailing: cellLabel,
                  trailingCls: b.cellStats == nil ? "na" : "ok",
                  footer: "车端原始采样，数值不代表故障，关注「概览」电芯评分。") {
            if let cell = b.cellStats {
                DSGroupRow(showsSeparator: b.probeStats != nil) {
                    VStack(spacing: TokensSpacing.sm) {
                        chartSubLabel("单体电压 (V)")
                        Chart(Array(cell.bars.enumerated()), id: \.offset) { (idx, v) in
                            BarMark(x: .value("序号", idx), y: .value("V", v))
                                .foregroundStyle(TokensPalette.success.opacity(0.7))
                                .cornerRadius(1.5)
                        }
                        .chartYAxis { AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) }
                        .frame(height: 96)
                        // Round 5 arbitration：单体电压柱状图原来完全没有 accessibility
                        // 修饰符，VoiceOver 无任何读出；参照同项目 DSTrendChart 的做法，
                        // 把图形折叠成一个元素，用文字摘要出最高/最低/压差。
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(Text("单体电压分布"))
                        .accessibilityValue(Text(cellChartSummary(cell, diff: b.diffV)))
                        HStack(spacing: TokensSpacing.sm) {
                            miniStat(cellNumLabel("最高", b.cellMaxNum), String(format: "%.3f", cell.max), "V")
                            miniStat(cellNumLabel("最低", b.cellMinNum), String(format: "%.3f", cell.min), "V")
                            if let dv = b.diffV {
                                miniStat("压差", String(format: "%.3f", dv), "V", warn: dv >= 0.05)
                            }
                        }
                    }
                    .padding(.vertical, TokensSpacing.sm)
                }
            }
            if let probe = b.probeStats {
                DSGroupRow(showsSeparator: false) {
                    VStack(spacing: TokensSpacing.sm) {
                        chartSubLabel("温度探针 (℃)")
                        Chart(Array(probe.bars.enumerated()), id: \.offset) { (idx, v) in
                            BarMark(x: .value("序号", idx), y: .value("℃", v))
                                .foregroundStyle(TokensPalette.ambient.opacity(0.55))
                                .cornerRadius(1.5)
                        }
                        .chartYAxis { AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) }
                        .frame(height: 80)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(Text("温度探针分布"))
                        .accessibilityValue(Text(probeChartSummary(probe, diff: b.diffT)))
                        HStack(spacing: TokensSpacing.sm) {
                            miniStat("最高", String(format: "%.1f", probe.max), "℃")
                            miniStat("最低", String(format: "%.1f", probe.min), "℃")
                            if let dt = b.diffT {
                                miniStat("温差", String(format: "%.1f", dt), "℃", warn: dt >= 5)
                            }
                        }
                    }
                    .padding(.vertical, TokensSpacing.sm)
                }
            }
        }
    }

    private func cellChartSummary(_ cell: CellStats, diff: Double?) -> String {
        var s = String(format: "%d 节采样，最高 %.3f V，最低 %.3f V", cell.bars.count, cell.max, cell.min)
        if let diff { s += String(format: "，压差 %.3f V", diff) }
        return s
    }

    private func probeChartSummary(_ probe: CellStats, diff: Double?) -> String {
        var s = String(format: "%d 个探针，最高 %.1f ℃，最低 %.1f ℃", probe.bars.count, probe.max, probe.min)
        if let diff { s += String(format: "，温差 %.1f ℃", diff) }
        return s
    }

    private func cellNumLabel(_ base: String, _ num: String?) -> String {
        guard let num, !num.isEmpty, num != "0", num != "--" else { return base }
        return "\(base)·第\(num)节"
    }

    // Moved verbatim from ChargeView's old `insulation(_:)`. Footer text
    // updated only to reflect the relocation: alarms used to be lower on
    // the same scroll list ("下面的"), they are now on the "概览" segment.
    private func insulation(_ e: EnergyModel) -> some View {
        DSSection(title: "高压安全",
                  footer: "越限时会在「概览」的电池告警里出现。") {
            DSGroupRow(showsSeparator: false) {
                DSKeyValueRow(key: "绝缘电阻", value: e.insulate,
                              valueCls: e.insulate == "--" ? "na" : "ok")
            }
        }
    }

    // Moved verbatim from ChargeView's old `voltageSampling(_:)`, with
    // disclaimer footers added on each DSSection (VehicleTelemetryView
    // style) since this is raw per-subsystem sampling detail.
    @ViewBuilder
    private func voltageSampling(_ b: BatteryModel) -> some View {
        if !b.subsystems.isEmpty || !b.tempSubs.isEmpty {
            VStack(spacing: TokensSpacing.xl) {
                if !b.subsystems.isEmpty {
                    DSSection(title: "电压采样",
                              footer: "车端原始明细，子系统编号含义随车型而异。") {
                        ForEach(Array(b.subsystems.enumerated()), id: \.element.num) { idx, s in
                            DSGroupRow(showsSeparator: idx < b.subsystems.count - 1) {
                                DSKeyValueRow(key: s.num == "--" ? "子系统" : "子系统 \(s.num)",
                                              value: joined([
                                                  s.count != "--" ? "\(s.count) 串" : "",
                                                  s.volt != "--" ? "\(s.volt) V" : "",
                                                  s.amp != "--" ? "\(s.amp) A" : "",
                                                  s.vMin != "--" && s.vMax != "--" ? "\(s.vMin)~\(s.vMax) V" : ""
                                              ]))
                            }
                        }
                    }
                }
                if !b.tempSubs.isEmpty {
                    DSSection(title: "温度采样",
                              footer: "车端原始明细，仅供技术排查。") {
                        ForEach(Array(b.tempSubs.enumerated()), id: \.element.num) { idx, t in
                            DSGroupRow(showsSeparator: idx < b.tempSubs.count - 1) {
                                DSKeyValueRow(key: t.num == "--" ? "子系统" : "子系统 \(t.num)",
                                              value: joined([
                                                  t.count != "--" ? "\(t.count) 路" : "",
                                                  t.tMin != "--" && t.tMax != "--" ? "\(t.tMin)~\(t.tMax) ℃" : ""
                                              ]))
                            }
                        }
                    }
                }
            }
        }
    }

    // Moved verbatim from ChargeView's old `motors(_:)`, with a
    // disclaimer footer added (VehicleTelemetryView style).
    @ViewBuilder
    private func motors(_ b: BatteryModel) -> some View {
        if !b.motors.isEmpty {
            DSSection(title: "动力电机",
                      footer: "驱动电机原始工况数据，随驾驶充电正常波动。") {
                ForEach(Array(b.motors.enumerated()), id: \.element.num) { idx, m in
                    DSGroupRow(showsSeparator: idx < b.motors.count - 1) {
                        DSKeyValueRow(key: m.num == "--" ? "电机" : "电机 \(m.num)",
                                      value: joined([
                                          m.state != "--" ? m.state : "",
                                          m.rpm != "--" ? "\(m.rpm) rpm" : "",
                                          m.torque != "--" ? "\(m.torque) N·m" : "",
                                          m.temp != "--" ? "\(m.temp) ℃" : "",
                                          m.inputV != "--" ? "\(m.inputV) V" : "",
                                          m.dcBus != "--" ? "\(m.dcBus) A" : ""
                                      ]))
                    }
                }
            }
        }
    }

    private func joined(_ parts: [String]) -> String {
        parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private func miniStat(_ k: String, _ v: String, _ unit: String, warn: Bool = false) -> some View {
        HStack(spacing: TokensSpacing.xs) {
            Text(k).font(TokensTypo.footnote).foregroundStyle(TokensPalette.secondary)
                .lineLimit(1).minimumScaleFactor(0.75)
            Text(v).font(TokensTypo.caption.weight(.bold)).monospacedDigit()
                .foregroundStyle(warn ? TokensPalette.error : TokensPalette.primary)
                .lineLimit(1).minimumScaleFactor(0.85)
            Text(unit).font(TokensTypo.caption2).foregroundStyle(TokensPalette.secondary)
                .lineLimit(1).minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, TokensSpacing.sm)
        // Round 17: 同心圆角，`minimum` 兜底到原来的 `TokensRadius.medium`。
        .background(TokensPalette.fillSubtle,
                    in: .rect(corners: .concentric(minimum: .fixed(TokensRadius.medium)), isUniform: true))
    }
}
