import Foundation

// MARK: - AN: connectivity + insurance/service due-date domains
// Split out of Analysis.swift (round 2) - see that file's header note.
// Were `private static func` before the split; now `static func` (internal)
// so `AN.summarize` in Analysis.swift can still call them.

extension AN {

    static func networkDomain(_ cache: [String: Any?]) -> DomainVerdict {
        let loc = VM.locStatus(cache)
        let e = VM.energy(cache, nil)
        let hasCtrl = cacheObject(cache, "control") != nil
        var d = DomainVerdict(key: "network", label: "网络", url: "",
                              cls: hasCtrl ? OK : NA, short: hasCtrl ? "在线" : "--",
                              title: hasCtrl ? "车辆在线" : "暂无数据", reasons: [], metrics: [])
        if hasCtrl {
            d.reasons.append(Reason(t: e.online.text, cls: e.online.cls == "ok" ? OK : WARN))
            if loc.gpsCls == "bad" {
                d.cls = WARN; d.short = "关注"
                d.reasons.append(Reason(t: "GPS 信号异常", cls: WARN))
            } else if loc.gpsCls == "ok" {
                d.reasons.append(Reason(t: "GPS 信号有效", cls: OK))
            }
            if !loc.satAlt.isEmpty && loc.satAlt != "--" { d.metrics.append(Metric(k: "卫星 / 海拔", v: loc.satAlt)) }
        }
        return d
    }

    static func serviceDomain(_ cache: [String: Any?], _ carRaw: [String: Any]?) -> DomainVerdict {
        let car = carRaw
        let insDays: Int? = car.flatMap { VM.daysUntil(ciPick($0, ["InsuranceEndDate"])) }
        let srvDays: Int? = car.flatMap { VM.daysUntil(ciPick($0, ["TserviceEndtime"])) }
        var d = DomainVerdict(key: "service", label: "服务", url: "/pages/vehicle/vehicle",
                              cls: NA, short: "--", title: "暂无到期信息", reasons: [], metrics: [])
        if let insDays {
            d.metrics.append(Metric(k: "保险到期",
                                    v: insDays < 0 ? "已过 \(abs(insDays)) 天" : "剩 \(insDays) 天"))
        }
        if let srvDays {
            d.metrics.append(Metric(k: "服务到期",
                                    v: srvDays < 0 ? "已过 \(abs(srvDays)) 天" : "剩 \(srvDays) 天"))
        }
        if insDays == nil && srvDays == nil { return d }
        d.cls = OK; d.short = "正常"; d.title = "保险 / 服务未到期"
        let insExpired = insDays.map { $0 < 0 } ?? false
        let srvExpired = srvDays.map { $0 < 0 } ?? false
        if insExpired || srvExpired {
            d.cls = BAD; d.short = "异常"; d.title = "存在已到期项目"
            if insExpired { d.reasons.append(Reason(t: "保险已到期，请及时续保", cls: BAD)) }
            if srvExpired { d.reasons.append(Reason(t: "车辆服务已到期", cls: BAD)) }
        } else {
            let insSoon = insDays.map { $0 <= 30 } ?? false
            let srvSoon = srvDays.map { $0 <= 30 } ?? false
            if insSoon || srvSoon {
                d.cls = WARN; d.short = "关注"; d.title = "即将到期"
                if insSoon { d.reasons.append(Reason(t: "保险 \(insDays!) 天后到期", cls: WARN)) }
                if srvSoon { d.reasons.append(Reason(t: "服务 \(srvDays!) 天后到期", cls: WARN)) }
            } else {
                d.reasons.append(Reason(t: "保险 / 服务均在有效期内", cls: OK))
            }
        }
        return d
    }
}
