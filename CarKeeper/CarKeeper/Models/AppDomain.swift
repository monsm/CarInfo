import Foundation
import SwiftUI
import CoreLocation


struct CommandRecord: Identifiable {
    let id = UUID()
    let cmd: String
    let name: String
    let startedAt: Date
    let finishedAt: Date?
    let success: Bool
    let confirmed: Bool
    let duration: TimeInterval

    var statusColor: Color {
        if !confirmed { return TokensPalette.warning }
        return success ? TokensPalette.success : TokensPalette.error
    }
    var iconName: String {
        if !confirmed { return "questionmark.circle.fill" }
        return success ? "checkmark.circle.fill" : "xmark.circle.fill"
    }
    var resultText: String {
        if !confirmed { return "未确认" }
        return success ? "成功" : "失败"
    }
    var statusCls: String {
        if !confirmed { return "na" }
        return success ? "ok" : "bad"
    }
    var durationText: String {
        guard duration > 0 else { return "--" }
        if duration < 60 { return String(format: "%.1fs", duration) }
        return "\(Int(duration / 60))min"
    }
}

struct EnergySample: Identifiable {
    let id = UUID()
    let timestamp: Date
    let soc: Int
    let range: Int
}

struct TripLog: Identifiable {
    var id: String {
        "\(startTime.timeIntervalSince1970)-\(endTime?.timeIntervalSince1970 ?? 0)-\(distanceKm)"
    }
    let startTime: Date
    let endTime: Date?
    let startLocation: CLLocation?
    let endLocation: CLLocation?
    let distanceKm: Double
    var durationText: String {
        let dur = (endTime?.timeIntervalSince(startTime) ?? 0) / 60
        return dur > 0 ? "\(Int(dur))min" : "--"
    }
    let startSoc: Int
    let endSoc: Int
    let kmPerPercent: Double?

    var startAddr: String = ""
    var endAddr: String = ""
    var distanceIsStraightLine: Bool = true
    var distanceLabel: String { distanceIsStraightLine ? "直线" : "表显里程" }
}

struct ParkingMark: Codable {
    let lat: Double
    let lng: Double
    let time: Date
    let address: String
}

struct ParkingVisit: Identifiable {
    let id = UUID()
    let location: CLLocation
    let time: Date
    let address: String
}

struct MapTarget: Equatable, Identifiable {
    let lat: Double
    let lng: Double
    let label: String
    var id: String { "\(lat),\(lng)" }
}

enum LinkStatus: String {
    case online = "在线"
    case weak = "弱网"
    case offline = "离线"
}

enum TripTracker {
    struct Open: Equatable {
        var startTime: Date
        var startSoc: Int
        var startLocation: CLLocation?
        var startMileage: Int?
        var startAddr: String
    }

    static func makeRecord(_ open: Open, distanceKm: Double, endSoc: Int,
                           endLocation: CLLocation?, at time: Date,
                           endAddr: String) -> TripLog {
        let socUsed = open.startSoc - endSoc
        let kmPerPercent: Double? = (socUsed > 0 && distanceKm > 0)
            ? distanceKm / Double(socUsed) : nil
        return TripLog(
            startTime: open.startTime,
            endTime: time,
            startLocation: open.startLocation,
            endLocation: endLocation,
            distanceKm: distanceKm,
            startSoc: open.startSoc,
            endSoc: endSoc,
            kmPerPercent: kmPerPercent,
            startAddr: open.startAddr,
            endAddr: endAddr,
            distanceIsStraightLine: distanceKm == 0 || open.startMileage == nil
        )
    }

    static func tripKm(open: Open?, endMileage: Int?) -> Double {
        guard let open, let end = endMileage,
              let start = open.startMileage, end >= start else { return 0 }
        return Double(end - start)
    }
}

enum ParkingTracker {
    static let minSeparation = 120.0

    static func shouldSkip(last: ParkingMark?, new: CLLocationCoordinate2D) -> Bool {
        guard let last else { return false }
        let d = CLLocation(latitude: last.lat, longitude: last.lng)
            .distance(from: CLLocation(latitude: new.latitude, longitude: new.longitude))
        return d < minSeparation
    }
}

enum CommandHistoryTracker {
    static let cap = 50

    static func insert(_ entry: CommandRecord, into list: [CommandRecord]) -> [CommandRecord] {
        var out = list
        out.insert(entry, at: 0)
        if out.count > cap { out = Array(out.prefix(cap)) }
        return out
    }
}


/// Parses the `jumpParam` / `JumpParam` field carried by push/event-message
/// rows from `pageReceiverInfoByTime` (see real log capture, e.g. the
/// FLAMEOUT/IGNITION rows whose `jumpParam` is itself a JSON string holding
/// `{"action":"INNER_JUMP","uri":"...","uriParams":{"lat":...,"lng":...}}`).
/// Pure JSON transform - lives in Models (not AppStore) so this file has no
/// dependency back up into the app's central store.
enum JumpParam {
    static func params(_ m: [String: Any]) -> [String: Any] {
        guard let raw = ciString(m, ["JumpParam", "jumpParam"]), !raw.isEmpty,
              let obj = jsonToAny(raw) else { return [:] }
        return (obj["uriParams"] as? [String: Any]) ?? obj
    }
}


enum TripBuilder {
    struct Event: Identifiable {
        let id: String
        let ignition: Bool
        let at: Date
        let coordinate: CLLocationCoordinate2D?
        let addr: String

        var location: CLLocation? {
            coordinate.map { CLLocation(latitude: $0.latitude, longitude: $0.longitude) }
        }
    }

    static func events(from messages: [[String: Any]]) -> [Event] {
        messages.compactMap { m -> Event? in
            guard let kind = ciString(m, ["InfoTypeId", "infoTypeId"])?.uppercased(),
                  kind == "IGNITION" || kind == "FLAMEOUT" else { return nil }
            let rawId = ciString(m, ["StubId", "stubId"]) ?? ciString(m, ["Id", "id"]) ?? ""
            let p = JumpParam.params(m)
            guard let at = VM.serverDate(p["gpsTime"])
                    ?? VM.serverDate(ciPick(m, ["CreatedAt", "createdAt"])) else { return nil }
            var coord: CLLocationCoordinate2D?
            if let lat = VM.vnum(p["lat"]), let lng = VM.vnum(p["lng"]) {
                coord = CLLocationCoordinate2D(latitude: lat, longitude: lng)
            }
            // 服务端偶尔返回没有 id 的事件。旧逻辑直接把它们丢掉，导致
            // 「点火→熄火」配对断裂或整段行程消失（2026-12 审计 DATA-4）。
            // 用「类型 + 时刻 + 坐标」拼一个稳定内容键，仍然可去重。
            // 坐标缺失时不能用 0,0 兜底（同秒同类型的两条真实事件会被合并），
            // 改用原始 CreatedAt 字符串；它缺失时再退回秒级时刻。
            let id: String
            if rawId.isEmpty {
                let stamp = Int(at.timeIntervalSince1970)
                let coordText: String
                if let c = coord {
                    coordText = String(format: "%.5f,%.5f", c.latitude, c.longitude)
                } else {
                    let rawTime = ciString(m, ["CreatedAt", "createdAt"]) ?? ""
                    coordText = "nocoord-" + (rawTime.isEmpty ? String(stamp) : rawTime)
                }
                id = "\(kind)-\(stamp)-\(coordText)"
            } else {
                id = rawId
            }
            return Event(id: id, ignition: kind == "IGNITION", at: at,
                         coordinate: coord, addr: (p["addrName"] as? String) ?? "")
        }.sorted { $0.at < $1.at }
    }

    static func displayTrips(from events: [Event]) -> [TripLog] {
        var out: [TripLog] = []
        var open: Event?
        for e in events {
            if e.ignition {
                open = e
            } else if let o = open {
                out.append(TripLog(
                    startTime: o.at, endTime: e.at,
                    startLocation: o.location, endLocation: e.location,
                    distanceKm: straightLineKm(o.coordinate, e.coordinate),
                    startSoc: 0, endSoc: 0,
                    kmPerPercent: nil,
                    startAddr: o.addr, endAddr: e.addr))
                open = nil
            }
        }
        if let o = open {
            out.append(TripLog(
                startTime: o.at, endTime: nil,
                startLocation: o.location, endLocation: nil,
                distanceKm: 0, startSoc: 0, endSoc: 0,
                kmPerPercent: nil))
        }
        return out
    }

    static func merge(fromMessages: [TripLog], stored: [TripLog]) -> [TripLog] {
        guard !fromMessages.isEmpty else { return stored }
        var byStart: [Date: TripLog] = [:]
        for t in fromMessages { byStart[t.startTime] = t }
        for t in stored {
            guard let cand = byStart[t.startTime] else {
                byStart[t.startTime] = t
                continue
            }
            var winner: TripLog
            var loser: TripLog
            if t.distanceKm > 0 || cand.distanceKm <= 0 {
                winner = t
                loser = cand
            } else {
                winner = cand
                loser = t
            }
            if winner.startAddr.isEmpty { winner.startAddr = loser.startAddr }
            if winner.endAddr.isEmpty { winner.endAddr = loser.endAddr }
            byStart[t.startTime] = winner
        }
        let all = Array(byStart.values)
        let openTrips = all.filter { $0.endTime == nil }.sorted { $0.startTime > $1.startTime }
        let closed = all.filter { $0.endTime != nil }
        return openTrips
            + closed.filter { $0.distanceKm > 0 }.sorted { $0.startTime > $1.startTime }
            + closed.filter { $0.distanceKm == 0 }.sorted { $0.startTime > $1.startTime }
    }

    private static func straightLineKm(_ a: CLLocationCoordinate2D?, _ b: CLLocationCoordinate2D?) -> Double {
        guard let a, let b else { return 0 }
        return CLLocation(latitude: a.latitude, longitude: a.longitude)
            .distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude)) / 1000
    }
}

struct CarFeatures {
    private let groups: [String: [String: Int]]

    init?(funCode: Any?) {
        let obj: [String: Any]?
        if let text = funCode as? String {
            obj = jsonToAny(text)
        } else {
            obj = funCode as? [String: Any]
        }
        guard let obj, !obj.isEmpty else { return nil }
        var out: [String: [String: Int]] = [:]
        Self.flatten(obj, prefix: "", into: &out)
        guard !out.isEmpty else { return nil }
        groups = out
    }

    private static func flatten(_ obj: [String: Any], prefix: String,
                                into out: inout [String: [String: Int]]) {
        var flags: [String: Int] = [:]
        for (key, value) in obj {
            if let dict = value as? [String: Any] {
                let child = prefix.isEmpty ? key : prefix + "/" + key
                flatten(dict, prefix: child, into: &out)
            } else if let n = ciNumber(obj, [key]) {
                flags[key] = Int(n)
            }
        }
        if !flags.isEmpty {
            var merged = out[prefix] ?? [:]
            for (k, v) in flags where merged[k] == nil { merged[k] = v }
            out[prefix] = merged
        }
    }

    func value(_ key: String, in group: String? = nil) -> Int? {
        if let group { return groups[group]?[key] }
        if let top = groups[""]?[key] { return top }
        for (_, flags) in groups where flags[key] != nil { return flags[key] }
        return nil
    }

    /// 能力位查询：同名开关可能同时出现在「燃油/通用」与「新能源」两组，
    /// 按车型决定优先组；两组都没有该键时返回 nil（未知，调用方保持显示）。
    func capability(_ key: String, isNEV: Bool) -> Bool? {
        let order = isNEV
            ? ["control/remoteBaseControl_XNY", "control/remoteBaseControl"]
            : ["control/remoteBaseControl", "control/remoteBaseControl_XNY"]
        for group in order {
            for k in [key, "#" + key] {
                if let v = value(k, in: group) { return v != 0 }
            }
        }
        return nil
    }

    func isOn(_ key: String, in group: String? = nil) -> Bool? {
        value(key, in: group).map { $0 != 0 }
    }
}

enum ChargingState {
    case charging
    case nearlyFull
    case notCharging
    case unknown

    init(raw: String?) {
        switch (raw ?? "").trimmingCharacters(in: .whitespaces) {
        case "1": self = .charging
        case "2": self = .nearlyFull
        case "3": self = .notCharging
        default: self = .unknown
        }
    }

    var isCharging: Bool { self == .charging || self == .nearlyFull }

    var text: String {
        switch self {
        case .charging: return "充电中"
        case .nearlyFull: return "即将充满"
        case .notCharging: return "未在充电"
        case .unknown: return "未充电"
        }
    }

    var cls: String {
        switch self {
        case .charging, .nearlyFull: return "ok"
        case .notCharging, .unknown: return "idle"
        }
    }
}
