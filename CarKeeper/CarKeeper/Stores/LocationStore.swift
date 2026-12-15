import Foundation
import Observation
import CoreLocation

// MARK: - Round 3 note — see VehicleStore.swift for the split rationale.
//
// `LocationStore` owns the car's location/heading/motion state and the
// locally-persisted parking history: the raw "location" and "pm25"
// response caches (pm25 is co-located here, not split into its own
// store, because its only consumer besides the debug raw-dump view is
// `VM`'s location-resolution fallback - see `resolvedWrapped` below),
// `mapFocus` (the map's "jump to this point" request), `currentLocation`,
// `isCarMoving`/`carHeadingDeg`, and all of `parkingLocation` /
// `parkingPoints` / `parkingHistory` / `saveParkingLocation`.
@MainActor
@Observable
final class LocationStore {

    /// Raw "location" response (`getCarLocation`, see `CACarLocation` in
    /// NetworkContracts.swift). Written by `AppStore.saveCache(_:)`.
    var cache: [String: Any]? = nil

    /// Raw "pm25" response (`getCarPm25ByCarId`, see `CACarPm25`).
    /// `CACarPm25.carLocationResp` is the fallback location source `VM`
    /// uses when the dedicated location cache is missing/empty - see
    /// `resolvedWrapped`.
    var pm25Cache: [String: Any]? = nil

    /// The map's "jump to this point" request (e.g. tapping a message
    /// with coordinates). Was `AppStore.mapFocus`.
    var mapFocus: AppStore.MapFocus? = nil

    /// Wraps this store's two raw caches back into the
    /// `[String: Any?]` shape `VM.isMovingFast`/`VM.headingDegFast` expect,
    /// so this store can reuse those already-tested pure functions
    /// unchanged instead of re-deriving the same resolution logic a third
    /// time (round 2 already deduped this fallback once, into
    /// `ViewModels+Location.swift`'s private `resolvedLocation`).
    private var resolvedWrapped: [String: Any?] { ["location": cache, "pm25": pm25Cache] }

    /// Same logic as the old `AppStore.currentLocation`: reads the
    /// dedicated location cache only, no pm25 fallback (that fallback is
    /// specific to `VM.locStatus`/`headingDegFast`'s heading/address
    /// resolution, not to this raw-coordinate accessor).
    var currentLocation: CLLocation? {
        guard let loc = CACarLocation(FlexObject(cache)), let lat = loc.lat, let lng = loc.lng else {
            return nil
        }
        return CLLocation(latitude: lat, longitude: lng)
    }

    var isCarMoving: Bool { VM.isMovingFast(resolvedWrapped) }

    var carHeadingDeg: Double { VM.headingDegFast(resolvedWrapped) }

    // MARK: - Parking tracking (moved verbatim from AppStore.swift)

    var parkingLocation: CLLocation? {
        get {
            if let data = UserDefaults.standard.data(forKey: "carkeeper_parking_loc"),
               let loc = try? NSKeyedUnarchiver.unarchivedObject(ofClass: CLLocation.self, from: data) {
                return loc
            }
            return nil
        }
        set {
            guard let loc = newValue else {
                UserDefaults.standard.removeObject(forKey: "carkeeper_parking_loc")
                return
            }
            if let data = try? NSKeyedArchiver.archivedData(withRootObject: loc, requiringSecureCoding: true) {
                UserDefaults.standard.set(data, forKey: "carkeeper_parking_loc")
            }
        }
    }

    var lastParkingTime: Date? {
        get { UserDefaults.standard.object(forKey: "carkeeper_parking_time") as? Date }
        set { UserDefaults.standard.set(newValue, forKey: "carkeeper_parking_time") }
    }

    nonisolated static let parkingPointsKey = "carkeeper_parking_points"

    /// Round 12：全项目唯一"精确坐标 + 详细地址 + 无时间上限"叠加的本机存储，
    /// 原来只有 200 条的数量上限；现在额外加一道 90 天的时间软上限，
    /// 两者同时生效（先按时间过滤掉过期记录，再按数量裁剪到最新 200 条）。
    static let parkingPointsMaxAge: TimeInterval = 90 * 24 * 3600

    var parkingPoints: [AppStore.ParkingPoint] {
        get {
            guard let data = UserDefaults.standard.data(forKey: Self.parkingPointsKey),
                  let list = try? JSONDecoder().decode([AppStore.ParkingPoint].self, from: data) else {
                return []
            }
            return list
        }
        set {
            let cutoff = Date().addingTimeInterval(-Self.parkingPointsMaxAge)
            let fresh = newValue.filter { $0.time >= cutoff }
            let capped = Array(fresh.suffix(200))
            if let data = try? JSONEncoder().encode(capped) {
                UserDefaults.standard.set(data, forKey: Self.parkingPointsKey)
            }
        }
    }

    var parkingHistory: [AppStore.ParkingRecord] {
        parkingPoints.map {
            AppStore.ParkingRecord(location: CLLocation(latitude: $0.lat, longitude: $0.lng),
                                   time: $0.time, address: $0.address)
        }
    }

    func saveParkingLocation(_ location: CLLocation?, at time: Date? = nil, address: String = "") {
        parkingLocation = location
        lastParkingTime = time ?? Date()
        guard let c = location?.coordinate else { return }
        var points = parkingPoints
        if ParkingTracker.shouldSkip(last: points.last, new: c) { return }
        points.append(AppStore.ParkingPoint(lat: c.latitude, lng: c.longitude,
                                            time: time ?? Date(), address: address))
        parkingPoints = points
    }

    // MARK: - "did the car actually move" de-dup for the .locationUpdated
    // notification, moved verbatim out of AppStore.saveCache.

    private var lastPostedLat = Double.nan
    private var lastPostedLng = Double.nan

    func noteIfMoved(lat: Double, lng: Double) -> Bool {
        let moved = !(abs(lat - lastPostedLat) < 0.00005 && abs(lng - lastPostedLng) < 0.00005)
        if moved {
            lastPostedLat = lat
            lastPostedLng = lng
        }
        return moved
    }
}
