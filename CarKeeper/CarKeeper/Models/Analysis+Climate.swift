import Foundation

// MARK: - AN: climate/cabin domain
// Split out of Analysis.swift (round 2) - see that file's header note.
// Was `private static func` before the split; now `static func` (internal)
// so `AN.summarize` in Analysis.swift can still call it.

extension AN {

    static func climateDomain(_ cache: [String: Any?]) -> DomainVerdict {
        let conf = VM.comfortStatus(cache)
        let hasCtrl = cacheObject(cache, "control") != nil
        var d = DomainVerdict(key: "climate", label: "座舱", url: "/pages/data/data?kind=env",
                              cls: hasCtrl ? OK : NA, short: hasCtrl ? "正常" : "--",
                              title: !hasCtrl ? "暂无数据" : (conf.acOn == nil ? "座舱状态正常" : (conf.acOn == true ? "空调运行中" : "空调已关闭")),
                              reasons: [], metrics: [])
        if conf.pmIn != "--" {
            d.metrics.append(Metric(k: "车内PM2.5", v: "\(conf.pmIn) μg/m³"))
            let pmIn = Double(conf.pmIn) ?? -1
            if pmIn >= 150 {
                d.cls = BAD; d.short = "异常"
                d.reasons.append(Reason(t: "车内 PM2.5 \(Int(pmIn)) μg/m³，建议开启内循环或净化", cls: BAD))
            } else if pmIn >= 75 {
                if d.cls != BAD { d.cls = WARN; d.short = "关注" }
                d.reasons.append(Reason(t: "车内 PM2.5 \(Int(pmIn)) μg/m³ 偏高", cls: WARN))
            }
        }
        if conf.cabinTemp != "--", let cabin = Double(conf.cabinTemp.replacingOccurrences(of: "℃", with: "")) {
            d.metrics.append(Metric(k: "车内温度", v: conf.cabinTemp))
            if cabin >= 35 || cabin <= 0 {
                if d.cls != BAD { d.cls = WARN; d.short = "关注" }
                d.reasons.append(Reason(t: "车内温度 \(conf.cabinTemp)，建议提前开启空调", cls: WARN))
            }
        }
        if d.cls == OK && hasCtrl && d.reasons.isEmpty {
            d.reasons.append(Reason(t: "温度 / 空气质量正常", cls: OK))
        }
        return d
    }
}
