import Foundation
import CoreLocation

// MARK: - Round 11 addition (data-mining pass)
//
// `LocationStore.parkingPoints` (persisted to UserDefaults, capped at 200,
// survives app relaunch - unlike `tripHistory`/`commandHistory`/
// `energyHistory`, which are in-memory only and reset on every launch,
// see REFACTOR_SUMMARY.md round 11 section) already drives
// `MapSpineData.clusterHotspots`, but that function only ever produces a
// visit *count* and a last-visit timestamp for the map's heat circles -
// nothing anywhere derives *when* the car tends to be at each place, which
// is the more interesting question for a "常去地点" feature than the bare
// count already shown.
//
// `clusterGroupIndices` below is the same ≤80m grouping rule
// `MapSpineData.clusterHotspots` used to carry as a private, Features-
// layer-only copy; it now lives here so Models owns the clustering
// primitive and `MapSpineData.clusterHotspots` calls into it instead of
// duplicating the loop (see that file's round 11 note). This keeps the
// existing map-hotspot behavior byte-for-byte identical while letting this
// file add the new time-of-day analysis on the same grouping.
//
// Validation: `parkingPoints` is pre-release local-only state (nothing in
// the current test account has any yet), so there is no "real log row" to
// point at for the data itself - only for the clustering/time-bucketing
// *algorithm*. That was validated with a small Python simulation built
// from real values pulled out of `changan_net_log_20260922.log`'s
// `getCarLocation`/`carPm25` responses: the repeated
// `"addrDesc":"汉阳区泰康同济(武汉)医院"` sample at
// `lat=30.522254572939122, lng=114.23230201777893` together with its real
// timestamps (`07:19:28`, `17:47:02`, `17:43:01`, `17:37:17`) were used as
// the seed for a 14-day synthetic recurrence (same place, mornings ~07:1x
// and evenings ~17:4x) plus one unrelated far-away point. The grouping
// correctly produced one 24-visit cluster (the lone far point stayed
// ungrouped, as `clusterHotspots` already requires ≥2 members) and the
// hour histogram came out bimodal (peak at both 07:00 and 17:00) - which
// is exactly what `peakHourWindows` below is designed to report as two
// separate windows instead of collapsing to a single, misleading "average
// hour".
struct PlaceHabit: Identifiable {
    let id: String
    let address: String
    let visits: Int
    let lastVisit: Date
    let center: CLLocationCoordinate2D
    /// Fraction (0...1) of visits that fell on a weekday (Mon-Fri).
    let weekdayRatio: Double
    /// Up to 2 "HH:00-HH:00" strings, busiest first.
    let timeWindows: [String]

    var patternText: String {
        var parts: [String] = []
        if !timeWindows.isEmpty {
            parts.append("常在 " + timeWindows.joined(separator: "、") + " 到访")
        }
        if visits >= 4 {
            if weekdayRatio >= 0.75 {
                parts.append("工作日为主")
            } else if weekdayRatio <= 0.25 {
                parts.append("周末为主")
            }
        }
        return parts.isEmpty ? "到访时间较分散" : parts.joined(separator: " · ")
    }
}

extension AN {
    /// Groups `records` by mutual proximity (≤`radiusMeters`, default 80m
    /// - identical to `MapSpineData.clusterHotspots`'s prior inline rule),
    /// optionally excluding points within 25m of `latest` (today's parking
    /// spot, which would otherwise always form its own trivial 1-member
    /// group). Returns index groups of size ≥2 only - a place visited
    /// exactly once is not a "frequent place".
    static func clusterGroupIndices(from records: [ParkingVisit], excluding latest: CLLocation?,
                                     radiusMeters: Double = 80) -> [[Int]] {
        var used = Array(repeating: false, count: records.count)
        var out: [[Int]] = []
        for seedIdx in records.indices where !used[seedIdx] {
            if let todaySpot = latest, todaySpot.distance(from: records[seedIdx].location) < 25 {
                used[seedIdx] = true
                continue
            }
            used[seedIdx] = true
            var group: [Int] = [seedIdx]
            for j in records.indices where j != seedIdx && !used[j] {
                if let todaySpot = latest, todaySpot.distance(from: records[j].location) < 25 { continue }
                if records[j].location.distance(from: records[seedIdx].location) <= radiusMeters {
                    used[j] = true
                    group.append(j)
                }
            }
            guard group.count >= 2 else { continue }
            out.append(group)
        }
        return out
    }

    static func placeHabits(from records: [ParkingVisit], excluding latest: CLLocation?) -> [PlaceHabit] {
        let groups = clusterGroupIndices(from: records, excluding: latest)
        let cal = Calendar.current
        var out: [PlaceHabit] = []
        for idxs in groups {
            let members = idxs.map { records[$0] }
            var lat = 0.0, lng = 0.0
            for m in members {
                lat += m.location.coordinate.latitude
                lng += m.location.coordinate.longitude
            }
            let n = Double(members.count)
            let center = CLLocationCoordinate2D(latitude: lat / n, longitude: lng / n)

            var addrCounts: [String: Int] = [:]
            for m in members where !m.address.isEmpty {
                addrCounts[m.address, default: 0] += 1
            }
            let addr = addrCounts.max(by: { $0.value < $1.value })?.key ?? "未知位置"

            var hist = Array(repeating: 0, count: 24)
            var weekdayCount = 0
            for m in members {
                hist[cal.component(.hour, from: m.time)] += 1
                let weekday = cal.component(.weekday, from: m.time) // 1=Sun...7=Sat
                if weekday != 1 && weekday != 7 { weekdayCount += 1 }
            }

            out.append(PlaceHabit(
                id: "habit-\(Int(center.latitude * 10000))-\(Int(center.longitude * 10000))",
                address: addr,
                visits: members.count,
                lastVisit: members.map(\.time).max() ?? Date(),
                center: center,
                weekdayRatio: Double(weekdayCount) / n,
                timeWindows: peakHourWindows(hist)
            ))
        }
        return out.sorted { $0.visits > $1.visits }
    }

    /// Finds up to `maxWindows` contiguous "busy" hour ranges in a 24-slot
    /// visit histogram: hours whose count is at least half the single
    /// busiest hour's count, merged while adjacent, reported busiest-total
    /// first. See this file's header note for the bimodal-pattern
    /// validation this was checked against.
    static func peakHourWindows(_ hist: [Int], maxWindows: Int = 2) -> [String] {
        guard let maxCount = hist.max(), maxCount > 0 else { return [] }
        let threshold = max(1, Int(ceil(Double(maxCount) / 2.0)))
        var ranges: [(start: Int, end: Int, total: Int)] = []
        var i = 0
        while i < 24 {
            guard hist[i] >= threshold else { i += 1; continue }
            var j = i
            var total = 0
            while j < 24 && hist[j] >= threshold {
                total += hist[j]
                j += 1
            }
            ranges.append((i, j, total))
            i = j
        }
        ranges.sort { $0.total > $1.total }
        return ranges.prefix(maxWindows).map { String(format: "%02d:00-%02d:00", $0.start, min(24, $0.end)) }
    }
}
