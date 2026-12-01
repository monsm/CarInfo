import Foundation

// MARK: - AN: body / tyre / safety domains
// Split out of Analysis.swift (round 2) - see that file's header note.
// These were `private static func` before the split; now `static func`
// (internal) so `AN.summarize` in Analysis.swift can still call them.

extension AN {

    static func bodyDomain(_ cache: [String: Any?]) -> DomainVerdict {
        let chips = VM.bodyStatus(cache)
        let bads = chips.filter { $0.cls == "bad" }
        let hasCtrl = cacheObject(cache, "control") != nil
        var d = DomainVerdict(key: "body", label: "车身", url: "",
                              cls: hasCtrl ? OK : NA, short: hasCtrl ? "正常" : "--",
                              title: hasCtrl ? "门窗锁正常" : "暂无数据", reasons: [], metrics: [])
        if !bads.isEmpty {
            d.cls = BAD; d.short = "异常"
            d.title = "车身 \(bads.count) 项未就绪"
            for c in bads.prefix(4) { d.reasons.append(Reason(t: "\(c.label)\(c.text)", cls: BAD)) }
        } else if hasCtrl {
            d.reasons.append(Reason(t: "车门 / 车窗 / 后备箱 / 天窗均已关闭", cls: OK))
        }
        return d
    }

    static func tyreDomain(_ cache: [String: Any?]) -> DomainVerdict {
        let t = VM.tyreStatus(cache)
        var d = DomainVerdict(key: "tyre", label: "胎压", url: "",
                              cls: t.alarmCls, short: t.alarmCls == "bad" ? "异常" : (t.alarmCls == "ok" ? "正常" : "--"),
                              title: t.alarmText, reasons: [], metrics: [])
        for i in t.items {
            if i.warn { d.reasons.append(Reason(t: "\(i.label) 胎压异常", cls: BAD)) }
            if i.kpa != "--" && !i.kpa.isEmpty { d.metrics.append(Metric(k: i.label, v: "\(i.kpa) kPa")) }
        }
        if t.alarmCls == "ok" {
            if t.tempRange != "--" {
                d.reasons.append(Reason(t: "四轮胎压正常 · 胎温 \(t.tempRange)", cls: OK))
            } else if cacheObject(cache, "control") != nil {
                d.reasons.append(Reason(t: "四轮胎压正常", cls: OK))
            }
        }
        return d
    }

    static func safetyDomain(_ cache: [String: Any?], control: [String: Any]?, hasCtrl: Bool) -> DomainVerdict {
        let chips = VM.bodyStatus(cache)
        let bads = chips.filter { ($0.label == "制动" || $0.label == "气囊") && $0.cls == "bad" }
        var d = DomainVerdict(key: "safety", label: "安全", url: "/pages/health/health",
                              cls: hasCtrl ? OK : NA, short: hasCtrl ? "正常" : "--",
                              title: "安全系统正常", reasons: [], metrics: [])
        if !bads.isEmpty {
            d.cls = BAD; d.short = "异常"; d.title = "安全系统报警"
            for c in bads { d.reasons.append(Reason(t: "\(c.label)\(c.text)", cls: BAD)) }
        } else if hasCtrl {
            let ml = ciNumber(control, ["MaxAlarmLevel"])
            if let ml, ml > 0 {
                d.cls = WARN; d.short = "关注"; d.title = "存在报警等级 \(Int(ml))"
                d.reasons.append(Reason(t: "整车最高报警等级 \(Int(ml))", cls: WARN))
            } else {
                d.reasons.append(Reason(t: "制动 / 气囊系统正常", cls: OK))
            }
        }
        return d
    }
}
