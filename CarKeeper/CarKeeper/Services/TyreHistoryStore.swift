import Foundation

// MARK: - Round 11 addition
//
// Same pattern as `CellHealthHistoryStore`: persists the tyre-temperature
// asymmetry (`AN.tyreAsymmetry`'s `maxDiffC`) over time so a persistently
// elevated left/right or front/rear temperature gap - which a single
// snapshot can't distinguish from one hot afternoon - shows up as a trend.
// One point at most every 15 minutes, capped at 600 (~6 days).
final class TyreHistoryStore {
    static let shared = TyreHistoryStore()

    struct Point: Codable, Identifiable {
        var id = UUID()
        let t: Date
        let v: Double // max pairwise tyre-temperature diff, °C
    }

    static let interval: TimeInterval = 15 * 60
    private let cap = 600
    private let key = "carkeeper_hist_tyrediff_v1"

    private(set) var points: [Point] = []

    private let saveQueue = DispatchQueue(label: "carkeeper.tyrehistory.save", qos: .utility)

    private init() { load() }

    func record(diffC: Double) {
        let now = Date()
        let due = points.last.map { now.timeIntervalSince($0.t) >= Self.interval } ?? true
        guard due else { return }
        points.append(Point(t: now, v: diffC))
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
