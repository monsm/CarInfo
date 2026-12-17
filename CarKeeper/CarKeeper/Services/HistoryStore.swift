import Foundation


final class HistoryStore {
    static let shared = HistoryStore()


    struct Point: Codable, Identifiable {
        var id = UUID()
        let t: Date
        let v: Double
    }

    static let socInterval: TimeInterval = 5 * 60
    static let powerInterval: TimeInterval = 60
    static let socJump = 2.0

    private let socCap = 2000
    private let powerCap = 1500

    private let socKey = "carkeeper_hist_soc_v1"
    private let powerKey = "carkeeper_hist_power_v1"
    private var activeCarId = ""

    func bind(carId: String) {
        guard carId != activeCarId else {
            return
        }
        flush()
        activeCarId = carId
        load()
    }


    private(set) var soc: [Point] = []
    private(set) var power: [Point] = []

    private var dirty = false
    private var lastSave = Date.distantPast
    private let saveThrottle: TimeInterval = 20
    private let saveQueue = DispatchQueue(label: "carkeeper.history.save", qos: .utility)

    private init() {
        load()
    }


    func record(socPct: Int, charging: Bool, powerKW: Double?) {
        let now = Date()

        if socPct > 0 {
            let due = soc.last.map { now.timeIntervalSince($0.t) >= Self.socInterval } ?? true
            let jumped = soc.last.map { abs(Double(socPct) - $0.v) >= Self.socJump } ?? false
            if due || jumped {
                soc.append(Point(t: now, v: Double(socPct)))
                trim(&soc, cap: socCap)
                dirty = true
            }
        }

        if charging, let p = powerKW, p > 0.05 {
            if power.last.map({ now.timeIntervalSince($0.t) >= Self.powerInterval }) ?? true {
                power.append(Point(t: now, v: p))
                trim(&power, cap: powerCap)
                dirty = true
            }
        }
        maybeSave(now)
    }


    func socSeries(hours: Double) -> [Point] { filter(soc, hours: hours) }
    func powerSeries(hours: Double) -> [Point] { filter(power, hours: hours) }

    private func filter(_ points: [Point], hours: Double) -> [Point] {
        guard let cut = Calendar.current.date(
            byAdding: .second, value: Int(-hours * 3600), to: Date()
        ) else { return points }
        return points.filter { $0.t >= cut }
    }


    func clear() {
        soc = []
        power = []
        activeCarId = ""
        saveQueue.sync {
            UserDefaults.standard.removeObject(forKey: socKey)
            UserDefaults.standard.removeObject(forKey: powerKey)
        }
    }


    private func trim<T>(_ array: inout [T], cap: Int) {
        if array.count > cap { array.removeFirst(array.count - cap) }
    }

    private func maybeSave(_ now: Date) {
        guard dirty, now.timeIntervalSince(lastSave) >= saveThrottle else { return }
        save()
        dirty = false
        lastSave = now
    }

    private func save() {
        let socSnapshot = soc
        let powerSnapshot = power
        let carId = activeCarId
        let socKey = self.socKey
        let powerKey = self.powerKey
        saveQueue.async {
            Self.write(socKey: socKey, powerKey: powerKey,
                       socSnapshot: socSnapshot, powerSnapshot: powerSnapshot, carId: carId)
        }
    }

    private func flush() {
        guard dirty else {
            return
        }
        let socSnapshot = soc
        let powerSnapshot = power
        let carId = activeCarId
        let socKey = self.socKey
        let powerKey = self.powerKey
        saveQueue.sync {
            Self.write(socKey: socKey, powerKey: powerKey,
                       socSnapshot: socSnapshot, powerSnapshot: powerSnapshot, carId: carId)
        }
        dirty = false
    }

    private static func write(socKey: String, powerKey: String,
                              socSnapshot: [Point], powerSnapshot: [Point], carId: String) {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .secondsSince1970
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .secondsSince1970
        var socDict = curveDict(socKey, decoder: dec)
        socDict[carId] = socSnapshot
        if let d = try? enc.encode(socDict) { UserDefaults.standard.set(d, forKey: socKey) }
        var powerDict = curveDict(powerKey, decoder: dec)
        powerDict[carId] = powerSnapshot
        if let d = try? enc.encode(powerDict) { UserDefaults.standard.set(d, forKey: powerKey) }
    }

    private static func curveDict(_ key: String, decoder: JSONDecoder) -> [String: [Point]] {
        guard let data = UserDefaults.standard.data(forKey: key) else {
            return [:]
        }
        if let dict = try? decoder.decode([String: [Point]].self, from: data) {
            return dict
        }
        if let legacy = try? decoder.decode([Point].self, from: data) {
            return ["": legacy]
        }
        return [:]
    }

    private func load() {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .secondsSince1970
        soc = curve(socKey, decoder: dec)
        power = curve(powerKey, decoder: dec)
    }

    private func curve(_ key: String, decoder: JSONDecoder) -> [Point] {
        guard let data = UserDefaults.standard.data(forKey: key) else {
            return []
        }
        if let dict = try? decoder.decode([String: [Point]].self, from: data) {
            if let mine = dict[activeCarId] {
                return mine
            }
            if let legacy = dict[""], !activeCarId.isEmpty {
                return legacy
            }
            return []
        }
        if let legacy = try? decoder.decode([Point].self, from: data) {
            return legacy
        }
        return []
    }
}
