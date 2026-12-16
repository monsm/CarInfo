import Foundation
import Observation
import CoreLocation

// MARK: - Round 3 note — see VehicleStore.swift for the split rationale.
//
// `TripStore` owns the drive-event ingestion pipeline and the trip
// history it produces: the raw "messages" response cache, `tripHistory`,
// the in-progress `currentTrip`, and `ingestEvents`. The old
// `AppStore.ingestEvents` read `soc`/`mileage` off `self.caches` (the
// charge/control caches) and called `self.saveParkingLocation(...)`
// directly; both of those were real cross-domain reads, so rather than
// giving this store a back-reference to its siblings, `ingestEvents` now
// takes `soc`/`mileage`/`fallbackSoc` as parameters and an `onParked`
// callback - `AppStore.saveCache(_:)` (the coordinator) supplies all
// three, reading `charge.cache`/`control.cache`/`charge.energyHistory`
// itself and forwarding parked events to `location.saveParkingLocation`.
// This store ends up with zero dependency on its siblings, same as the
// other five.
@MainActor
@Observable
final class TripStore {

    /// Raw "messages" response (`pageReceiverInfoByTime`). Written by
    /// `AppStore.saveCache(_:)`. Was `AppStore.caches["messages"]`.
    var messagesCache: [[String: Any]]? = nil

    var messages: [MessageItem] {
        guard let cache = messagesCache else {
            return []
        }
        return MessageDecoder.decode(cache, readSet: MessageReadState.load())
    }

    /// Completed trips, most recent first, capped at 50.
    var tripHistory: [AppStore.TripRecord] = []

    private var currentTrip: AppStore.OpenTrip? = nil

    private var processedEventOrder: [String] {
        get { UserDefaults.standard.stringArray(forKey: "carkeeper_processed_event_ids") ?? [] }
        set { UserDefaults.standard.set(Array(newValue.suffix(2000)),
                                        forKey: "carkeeper_processed_event_ids") }
    }

    /// `soc`/`endSoc` used to default to `nil` and fall back internally to
    /// `AppStore.energyHistory.last?.soc ?? 0` - per `API-FIELD-MAP.md`
    /// (line 928) and a project-wide ripgrep, this store's only caller of
    /// either method is `ingestEvents` below, which always resolves that
    /// same fallback itself before calling. So the two methods now take a
    /// plain, already-resolved `Int` - the old internal `?? energyHistory
    /// .last?.soc ?? 0` fallback branch is genuinely dead with the single
    /// real caller always supplying a value, and keeping it would just be
    /// unreachable code wearing an `Int?` parameter.
    func startTrip(_ location: CLLocation? = nil, soc: Int = 0,
                   at time: Date? = nil, mileage: Int? = nil, addr: String = "") {
        let start = time ?? Date()
        currentTrip = AppStore.OpenTrip(startTime: start, startSoc: soc,
                                        startLocation: location, startMileage: mileage, startAddr: addr)
        if abs(start.timeIntervalSinceNow) < 180 {
            DriveTrace.shared.begin()
        }
    }

    @discardableResult
    func endTrip(distanceKm: Double, endSoc: Int = 0,
                 endLocation: CLLocation? = nil, at time: Date? = nil,
                 endAddr: String = "") -> AppStore.TripRecord? {
        guard let trip = currentTrip else { return nil }
        let endedAt = time ?? Date()
        let record = TripTracker.makeRecord(trip, distanceKm: distanceKm, endSoc: endSoc,
                                            endLocation: endLocation, at: endedAt,
                                            endAddr: endAddr)
        tripHistory.insert(record, at: 0)
        if tripHistory.count > 50 { tripHistory = Array(tripHistory.prefix(50)) }
        currentTrip = nil
        if abs(endedAt.timeIntervalSinceNow) < 180 {
            DriveTrace.shared.end()
        }
        return record
    }

    /// Clears any in-progress trip without recording it - used by
    /// `AppStore.logout()` only (the old `AppStore.logout` reset
    /// `currentTrip = nil` directly since it was a private property on
    /// the same type; here it's private to this store, so logout needs
    /// this one extra accessor).
    func resetOpenTrip() { currentTrip = nil }

    func resetIngestion() {
        currentTrip = nil
        messagesCache = nil
        processedEventOrder = []
    }

    /// Same body as the old `AppStore.ingestEvents(_:)`. `carId`, `soc`,
    /// `mileage` replace reads of `self.carId`/`self.caches`; `fallbackSoc`
    /// replaces the old `energyHistory.last?.soc ?? 0` fallback (now
    /// resolved once by the caller instead of inside `startTrip`/
    /// `endTrip` - see those methods' doc comments); `onParked` replaces
    /// the direct `self.saveParkingLocation(...)` call.
    func ingestEvents(_ messages: [[String: Any]], carId: String, soc: Int?, mileage: Int?,
                      fallbackSoc: Int, onParked: (CLLocation?, Date, String) -> Void) {
        guard !carId.isEmpty else { return }
        var order = processedEventOrder
        var seen = Set(order)
        let mine = messages.filter { (ciString($0, ["realReceiverId"]) ?? carId) == carId }
        let ordered = TripBuilder.events(from: mine)
            .filter { !seen.contains($0.id) }
        guard !ordered.isEmpty else { return }

        let resolvedSoc = soc ?? fallbackSoc
        for e in ordered {
            if seen.insert(e.id).inserted {
                order.append(e.id)
            }
            if e.ignition {
                startTrip(e.location, soc: resolvedSoc, at: e.at, mileage: mileage, addr: e.addr)
            } else {
                var distance = TripTracker.tripKm(open: currentTrip, endMileage: mileage)
                if distance == 0, let start = currentTrip?.startLocation, let end = e.location {
                    distance = start.distance(from: end) / 1000
                }
                _ = endTrip(distanceKm: distance, endSoc: resolvedSoc, endLocation: e.location, at: e.at,
                            endAddr: e.addr)
                onParked(e.location, e.at, e.addr)
            }
        }
        processedEventOrder = order
    }
}
