import Foundation

// MARK: - Round 11 addition
//
// Same append/throttle/cap/persist pattern as `HistoryStore` (SOC +
// charging-power), applied to the new cell-consistency score from
// `AN.cellConsistencyScore` (`Models/Analysis+BatteryHealth.swift`) so the
// battery page can show "is pack consistency drifting" over days, not just
// a single live snapshot. One point at most every 20 minutes, capped at
// 500 points (~7 days at that spacing) - deliberately coarser than
// `HistoryStore`'s SOC cadence (5 min): a cell pack's consistency changes
// on a much slower timescale than SOC, so finer sampling would just bloat
// storage without adding signal.
final class CellHealthHistoryStore {
    static let shared = CellHealthHistoryStore()

    struct Point: Codable, Identifiable {
        var id = UUID()
        let t: Date
        let v: Double // score, 0...100
    }

    static let interval: TimeInterval = 20 * 60
    private let cap = 500
    private let key = "carkeeper_hist_cellhealth_v1"

    private(set) var points: [Point] = []

    private let saveQueue = DispatchQueue(label: "carkeeper.cellhealth.save", qos: .utility)

    private init() { load() }

    func record(score: Int) {
        let now = Date()
        let due = points.last.map { now.timeIntervalSince($0.t) >= Self.interval } ?? true
        guard due else { return }
        points.append(Point(t: now, v: Double(score)))
        if points.count > cap { points.removeFirst(points.count - cap) }
        save()
    }

    func series(days: Double) -> [Point] {
        guard let cut = Calendar.current.date(byAdding: .hour, value: Int(-days * 24), to: Date()) else {
            return points
        }
        return points.filter { $0.t >= cut }
    }

    func clear() {
        points = []
        saveQueue.sync { UserDefaults.standard.removeObject(forKey: key) }
    }

    private func save() {
        let snapshot = points
        let key = self.key
        saveQueue.async {
            let enc = JSONEncoder()
            enc.dateEncodingStrategy = .secondsSince1970
            if let d = try? enc.encode(snapshot) { UserDefaults.standard.set(d, forKey: key) }
        }
    }

    private func load() {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .secondsSince1970
        if let d = UserDefaults.standard.data(forKey: key), let v = try? dec.decode([Point].self, from: d) {
            points = v
        }
    }
}
