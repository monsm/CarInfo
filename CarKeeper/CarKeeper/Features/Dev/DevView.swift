import SwiftUI
import UIKit


struct DevView: View {
    @Environment(AppStore.self) private var store
    @State private var showClearConfirm = false
    @State private var logTick = 0
    @ObservedObject private var memory = MemoryMonitor.shared
    @ObservedObject private var networkQuality = NetworkQualityMonitor.shared
    @ObservedObject private var chargeMonitor = ChargingStatusMonitor.shared

    var body: some View {
        VStack(alignment: .leading, spacing: TokensSpacing.lg) {
            // Round 10 redesign: this used to be a single 11-row
            // `kvGroup("运行状态", ...)` mixing local cache counts
            // (指令历史/能耗记录), vehicle business data (车辆ID/车端里程/
            // 保养计划/上次保养里程) and raw system diagnostics (内存占用/
            // 网络延迟/网络可达/充电监控) in one undifferentiated list with
            // no status color on any row - for an engineering page, that
            // is exactly the "everything in one flat dump" problem: you
            // cannot scan it for "what's wrong right now" without reading
            // every line. Split into three groups that mirror what an
            // engineer is actually asking when they open this page ("what
            // did we cache", "what does the car say", "is the device/
            // network healthy") and colored the handful of rows that have
            // an unambiguous good/bad reading, reusing the exact ok/warn/
            // bad thresholds `ViewModels+Vehicle.swift` already uses for
            // the same `MaintenancePlan.remaining` value elsewhere.
            kvGroup("本机缓存", cacheRows)
            kvGroup("车辆与保养", vehicleRows)
            kvGroup("系统与网络诊断", systemRows)
            diagnosticsGroups
            actionsGroup
            // Round 5 arbitration：这个可切换 8 种 Kind（全量车况/充电/定位/环境/
            // 用户/车辆档案/检测报告原文/全量分析）的原始数据浏览器原来固定挂在
            // "车辆→健康"页底部，与这里的诊断信息职责重叠。现在搬到"我的→诊断"，
            // 健康页本身只保留与健康检测直接相关的内容。
            RawDataSection(kind: .analysis)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task { networkQuality.measureLatency() }
        .confirmationDialog("清除全部车端缓存？", isPresented: $showClearConfirm, titleVisibility: .visible) {
            Button("清除缓存", role: .destructive) {
                store.clearCache()
                TokensHaptic.result(true)
                ToastManager.shared.show("缓存已清除", icon: "trash")
            }
            Button("取消", role: .cancel) { }
        } message: {
            Text("只清空车况、充电、定位、环境、检测、消息缓存，不会退出登录。")
        }
    }


    private func kvGroup(_ title: String, _ rows: [(String, String, String)],
                         footer: String? = nil) -> some View {
        DSGroup(title: title, footer: footer) {
            ForEach(Array(rows.enumerated()), id: \.offset) { idx, row in
                DSGroupRow(showsSeparator: idx < rows.count - 1) {
                    DSKeyValueRow(key: row.0, value: row.1, valueCls: row.2, mono: false)
                }
            }
        }
    }


    private var cacheRows: [(String, String, String)] {
        [
            ("指令历史", "\(store.control.commandHistory.count) 条", "na"),
            ("能耗记录", "\(store.charge.energyHistory.count) 次", "na")
        ]
    }

    private var vehicleRows: [(String, String, String)] {
        let mileage = UserDefaults.standard.integer(forKey: AppStore.currentMileageKey)
        let lastService = UserDefaults.standard.integer(forKey: MaintenanceConstants.lastServiceMileageKey)
        let plan = store.vehicle.maintenancePlan(control: store.control.cache)

        return [
            ("车辆 ID", store.vehicle.carId.isEmpty ? "—" : store.vehicle.carId, "na"),
            ("车端里程", mileage > 0 ? "\(mileage) km" : "未取到", "na"),
            ("保养计划", plan.map { p in
                let src = p.fromServer ? "车厂计划" : "本机记录"
                return "\(p.last) + \(p.interval) = \(p.next) km（\(src)，当前 \(p.current)）"
            } ?? "未登记", plan.map(planCls) ?? "na"),
            ("上次保养里程", lastService > 0 ? "\(lastService) km" : "未设置", "na")
        ]
    }

    private var systemRows: [(String, String, String)] {
        [
            ("网络状态", networkText, networkCls),
            ("内存占用", memory.usedMemoryMB > 0
                ? String(format: "%.1f MB", memory.usedMemoryMB) + "（\(memoryLevelText)）"
                : "采样中…", memoryCls),
            ("网络延迟", networkQuality.latency > 0
                ? String(format: "%.0f ms", networkQuality.latency) + " · \(networkQuality.connectionType)"
                : "未测出", "na"),
            ("网络可达", networkQuality.isReachable ? "可达" : "不可达",
             networkQuality.isReachable ? "ok" : "bad"),
            ("充电监控", chargeMonitor.summary, "na")
        ]
    }

    // Round 10 redesign: same ok(<=0 overdue)/warn(<5000km)/else-ok
    // reading `ViewModels+Vehicle.swift`'s `vehicleSummary()` already
    // applies to `MaintenancePlan.remaining` for the vehicle page's
    // service reminder - reused verbatim so the two pages never disagree
    // about what counts as "due soon" for the same underlying number.
    private func planCls(_ p: VM.MaintenancePlan) -> String {
        if p.remaining <= 0 { return "bad" }
        if p.remaining < 5000 { return "warn" }
        return "ok"
    }

    private var networkCls: String {
        switch store.networkStatus {
        case .online: return "ok"
        case .weak: return "warn"
        case .offline: return "bad"
        }
    }

    private var memoryCls: String {
        switch memory.warningLevel {
        case 2: return "bad"
        case 1: return "warn"
        default: return "ok"
        }
    }

    private var memoryLevelText: String {
        switch memory.warningLevel {
        case 2: return "临界"
        case 1: return "偏高"
        default: return "正常"
        }
    }

    private var networkText: String { store.networkStatus.rawValue }

    private var diagnosticsGroups: some View {
        VStack(alignment: .leading, spacing: TokensSpacing.lg) {
            MessageProbeSection()
            rawLogGroup
        }
    }

    private var rawLogGroup: some View {
        let entries = RawLogStore.shared.allEntries()
        return DSGroup(title: "原始日志", trailing: "\(entries.count) 条",
                       footer: "最近 60 条，内存里：token / 控车码 / 车牌 / 坐标已打码。" +
                               "报「消息拿不到」时，先看 pageReceiverInfoByTime 那条的 status 与长度。") {
            DSGroupRow {
                DSRow(icon: "arrow.clockwise", title: "重新读取") { logTick += 1 }
            }
            DSGroupRow {
                DSRow(icon: "doc.on.doc", title: "复制全部日志") {
                    UIPasteboard.general.string = RawLogStore.shared.joined()
                    TokensHaptic.result(true)
                    ToastManager.shared.show("原始日志已复制", icon: "doc.on.doc.fill")
                }
            }
            if entries.isEmpty {
                DSGroupRow(showsSeparator: false) {
                    Text("还没有请求记录")
                        .font(TokensTypo.footnote)
                        .foregroundStyle(TokensPalette.secondary)
                }
            } else {
                ForEach(Array(entries.prefix(8).enumerated()), id: \.offset) { idx, e in
                    DSGroupRow(showsSeparator: idx < min(8, entries.count) - 1) {
                        VStack(alignment: .leading, spacing: TokensSpacing.xxs) {
                            Text(Self.logHeadline(e))
                                .font(TokensTypo.fixed(11, weight: .regular).monospacedDigit())
                                .foregroundStyle(TokensPalette.primary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Text("\(e.count) 字符")
                                .font(TokensTypo.caption2)
                                .foregroundStyle(TokensPalette.tertiary)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
        .id(logTick)
    }

    private static func logHeadline(_ entry: String) -> String {
        entry.split(separator: "\n").first.map(String.init) ?? entry
    }


    private var actionsGroup: some View {
        DSGroup(title: "操作", footer: "诊断信息包含版本、车辆 ID、缓存与网络状态，用于报障。") {
            DSGroupRow {
                DSRow(icon: "doc.on.doc", title: "复制诊断信息") {
                    UIPasteboard.general.string = diagnostics
                    TokensHaptic.result(true)
                    ToastManager.shared.show("诊断信息已复制", icon: "doc.on.doc.fill")
                }
            }
            DSGroupRow(showsSeparator: false) {
                DSRow(icon: "trash", title: "清除缓存", subtitle: "不会退出登录") {
                    showClearConfirm = true
                }
            }
        }
    }

    private var diagnostics: String {
        var lines = ["【CarKeeper 诊断信息】", "版本 \(AppInfo.versionLine)"]
        lines.append("车辆 ID：\(store.vehicle.carId.isEmpty ? "未绑定" : store.vehicle.carId)")
        lines.append("登录状态：\(store.isLoggedIn ? "已登录" : "未登录")")
        lines.append("网络状态：\(networkText)")
        for row in cacheRows + vehicleRows + systemRows { lines.append("\(row.0)：\(row.1)") }
        return lines.joined(separator: "\n")
    }

}
