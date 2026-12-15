import Foundation

// MARK: - VM: "全车参数" (full vehicle telemetry) domain
//
// Round 6 addition (requirement B: "把车的所有参数都实现功能点给用户查看").
// Groups together real `getControlStatus` / `getMyCars` fields that were,
// before this pass, either not modeled anywhere (see the new fields added
// to `CAControlStatus`/`CACar` in NetworkContracts.swift this same round)
// or modeled but only ever read by the developer-facing raw dump
// (`RawDataSection`/`DevView`) - never by a production, user-facing screen.
// Feeds the new `VehicleTelemetryView` (Features/Vehicle), which is wired
// in as the fourth tab ("参数") of the 车辆 module.
//
// Every `*Status` / `*Alarm` field below follows the same "0 = 正常,
// 非 0 = 异常/报警" convention this codebase already established for every
// other such field (see `VM.bodyStatus`'s `guardChip`, `VM.activeAlarms`) -
// reusing that convention here rather than inventing a new one.

extension VM {

    struct TelemetryRow: Identifiable {
        let id = UUID()
        let label: String
        let value: String
        /// "ok" / "bad" / "warn" / "na" - same status-color vocabulary used
        /// by `TokensPalette.statusColor` and `DSKeyValueRow.valueCls`.
        let cls: String
        /// Round 7 arbitration: true for rows whose `value` is a plain
        /// measured number (speed, pedal %) rather than status text - these
        /// should render with the project's monospaced digit convention.
        var isNumeric: Bool = false
    }

    struct TelemetryGroup: Identifiable {
        let id = UUID()
        let title: String
        let rows: [TelemetryRow]
        let footer: String?
    }

    /// Shared "0 = 正常" flag-to-row helper for the `*Status`/`*Alarm`
    /// fields in this group - see the file header for why this convention
    /// is safe to reuse rather than a new invention.
    private static func flagRow(_ label: String, _ value: Double?,
                                _ okText: String = "正常",
                                _ badText: String = "异常") -> TelemetryRow? {
        guard let value else { return nil }
        let ok = value == 0
        return TelemetryRow(label: label, value: ok ? okText : badText, cls: ok ? "ok" : "bad")
    }

    static func fullTelemetry(_ cache: [String: Any?], _ carRaw: [String: Any]?) -> [TelemetryGroup] {
        // Round 16 note: kept alongside the typed `control` below because
        // `protocolVer`/`ignitionTime`/`lastLoginTime` (migrated here from
        // VehicleView's old default "车况" group - see REFACTOR_SUMMARY.md
        // round 16 section) are not modeled on `CAControlStatus` (see this
        // file's "nothing in this app consumes" header note) - read them
        // the same raw way the old call site did, via `ci*` directly.
        let controlRaw = ciVal(cache, "control")
        let control = CAControlStatus(FlexObject(controlRaw))
        let car = CACar(FlexObject(carRaw))
        var groups: [TelemetryGroup] = []

        // MARK: 整车状态
        var statusRows: [TelemetryRow] = []
        if let mode = control?.carMode {
            statusRows.append(TelemetryRow(label: "整车模式代码", value: "\(mode)", cls: "na"))
        }
        if let spd = control?.vehicleSpeed {
            statusRows.append(
                TelemetryRow(label: "实时车速（车端上报）",
                             value: "\(Int(spd.rounded())) km/h",
                             cls: "na", isNumeric: true)
            )
        }
        // Round 16 addition: migrated from VehicleView's default "车况"
        // group (see REFACTOR_SUMMARY.md round 16 section for why) - this
        // is a point-in-time vehicle-state timestamp, so it belongs next to
        // carMode/vehicleSpeed rather than the connectivity-flavored fields
        // below.
        if let ign = ciString(controlRaw, ["ignitionTime"]), !ign.isEmpty {
            statusRows.append(TelemetryRow(label: "点火时间", value: ign, cls: "na"))
        }
        if !statusRows.isEmpty {
            groups.append(TelemetryGroup(title: "整车状态", rows: statusRows,
                                        footer: "模式代码含义随车型配置不同，仅作透明展示，不代表故障。"))
        }

        // MARK: 钥匙提醒
        var keyRows: [TelemetryRow] = []
        if let r = flagRow("钥匙状态", control?.keyAlarm) { keyRows.append(r) }
        if let r = flagRow("钥匙电量", control?.keyLowPower, "正常", "电量低，请更换钥匙电池") { keyRows.append(r) }
        if !keyRows.isEmpty {
            groups.append(TelemetryGroup(title: "钥匙提醒", rows: keyRows, footer: nil))
        }

        // MARK: 高压与电驱系统
        var hvRows: [TelemetryRow] = []
        if let s = control?.dcStatus {
            // Round 7 arbitration: dcStatus 被证实恒为 1（真实抓包两次采样、
            // 车辆均完全正常时都是 1），且 API-FIELD-MAP.md 明确把 carStatus/
            // carMode/dcStatus 标成"仍无映射→显示原文"。之前把它当 0=正常
            // 的告警位处理是错的，会在几乎所有真实设备状态下显示一个误导性
            // 的黄色"代码 1"。改为按文档要求显示原文，不赋正常/异常语义。
            hvRows.append(TelemetryRow(label: "DC-DC 转换器状态码", value: "\(s)", cls: "na"))
        }
        if let r = flagRow("DC-DC 状态报警", control?.dcdcStatusAlarm) { hvRows.append(r) }
        if let r = flagRow("DC-DC 温度报警", control?.dcdcTemperatureAlarm) { hvRows.append(r) }
        // Round 7 arbitration: 这两个 *Status 字段和 dcStatus 一样，命名上是
        // "状态位"而非"*Alarm"，从未被 API-FIELD-MAP.md 核实过"0=正常"的
        // 约定是否成立——当前抓包样本恰好都是 0，不代表语义已验证。同样
        // 显示原文而不是编造 ok/warn 判定。
        if let v = control?.powerBatteryStatus {
            hvRows.append(TelemetryRow(label: "动力电池系统状态码", value: "\(Int(v))", cls: "na"))
        }
        if let v = control?.batteryPowerSystemStatus {
            hvRows.append(TelemetryRow(label: "电池电源系统状态码", value: "\(Int(v))", cls: "na"))
        }
        // Round 8 addition (information-completeness audit): real spec
        // field (电机数量), modeled this round, never shown anywhere before.
        if let n = control?.driveMotorNum {
            hvRows.append(TelemetryRow(label: "驱动电机数量", value: "\(n)", cls: "na"))
        }
        if !hvRows.isEmpty {
            groups.append(TelemetryGroup(title: "高压与电驱系统", rows: hvRows,
                                        footer: "“动力电池系统状态”“电池电源系统状态”名称相近，" +
                                                "但来源不同；状态码按原文展示，不代表故障。"))
        }

        // MARK: 踏板与换挡
        var pedalRows: [TelemetryRow] = []
        if let v = control?.accPedal {
            pedalRows.append(
                TelemetryRow(label: "加速踏板开度（原始值）",
                             value: "\(Int(v.rounded()))",
                             cls: "na", isNumeric: true)
            )
        }
        if let v = control?.brakePedal {
            pedalRows.append(TelemetryRow(label: "制动踏板", value: v == 0 ? "未踩下" : "踩下", cls: "na"))
        }
        if let v = control?.shiftPositionStatus {
            pedalRows.append(TelemetryRow(label: "换挡状态码", value: "\(Int(v))", cls: "na"))
        }
        if !pedalRows.isEmpty {
            groups.append(TelemetryGroup(title: "踏板与换挡", rows: pedalRows,
                                        footer: "静止上锁时通常为 0 / 未踩下；踏板开度按原始数值展示。"))
        }

        // MARK: 胎温监测
        // Round 7 arbitration: tireTemperatureStatus 同属未核实的 *Status
        // 字段族，不再擅自赋予 0=正常的告警语义，显示原文。
        if let v = control?.tireTemperatureStatus {
            groups.append(TelemetryGroup(
                title: "胎温监测",
                rows: [TelemetryRow(label: "胎温监测状态码", value: "\(Int(v))", cls: "na")],
                footer: "四轮胎温胎压见“车控”车身状态卡片；状态码按原文展示。"))
        }

        // MARK: 车联网与隐私
        var netRows: [TelemetryRow] = []
        if let st = car?.tserviceStatus, !st.isEmpty {
            let text = st.lowercased() == "active" ? "已开通" : st
            netRows.append(TelemetryRow(label: "车联网服务状态", value: text,
                                        cls: st.lowercased() == "active" ? "ok" : "na"))
        }
        if let end = VM.antiSentinel(car?.tserviceEndtime) {
            netRows.append(TelemetryRow(label: "服务到期时间", value: end, cls: "na"))
        }
        if let pv = car?.isPrivacyDrvingHistory {
            netRows.append(TelemetryRow(label: "行程隐私保护", value: pv != 0 ? "已开启" : "未开启",
                                        cls: pv != 0 ? "ok" : "na"))
        }
        // Round 16 addition: migrated from VehicleView's default "车况"
        // group (see REFACTOR_SUMMARY.md round 16 section) - protocol
        // version and login time are both about the car's connection to
        // the backend, so they join the other connectivity rows here even
        // though they come from the control-status cache rather than
        // `CACar` like the rows above.
        if let pv = ciNumber(controlRaw, ["protocolVer"]) {
            netRows.append(TelemetryRow(label: "协议版本", value: "V\(pv)", cls: "na"))
        }
        if let ll = ciString(controlRaw, ["lastLoginTime"]), !ll.isEmpty {
            netRows.append(TelemetryRow(label: "登录时间", value: ll, cls: "na"))
        }
        if !netRows.isEmpty {
            groups.append(TelemetryGroup(title: "车联网与隐私", rows: netRows,
                                        footer: "“协议版本”“登录时间”与上方来源不同，仅主题归并。"))
        }

        return groups
    }
}
