import Foundation
import Observation

// MARK: - Round 3 note
//
// This is one of six domain sub-stores that `AppStore` now actually
// decomposes into (see AppStore.swift's header note and
// REFACTOR_SUMMARY.md's round 3 section for the full before/after map).
// Unlike round 2's `// MARK:` section comments, this is a REAL split: the
// stored properties that used to live directly on `AppStore` now live here,
// nowhere else, and every call site across the app was updated to the new
// `store.vehicle.xxx` access path (verified with ripgrep after the move).
//
// `VehicleStore` owns vehicle identity (the car list, the selected car, the
// selected car's id) and the maintenance-mileage bookkeeping that is keyed
// off that identity (`totalMileage`, `lastServiceMileage`,
// `maintenancePlan`). It does NOT own the raw "control" response cache
// (that is `ControlStore.cache`) - `maintenancePlan(control:)` takes it as
// a parameter instead of reaching across to another store, so this store
// has zero dependency on its siblings and AppStore (the coordinator) is
// the only thing that wires the two together. This mirrors how `VM`'s pure
// functions are called: dependencies are passed in, not pulled through a
// back-reference.
@MainActor
@Observable
final class VehicleStore {

    /// Raw car list from `getMyCars` (see NetworkContracts.swift `CACar`).
    var cars: [[String: Any]] = []

    /// The currently selected car's raw dict (one entry of `cars`, or the
    /// single result of `getMyCars` when there's only one).
    var car: [String: Any]? = nil

    /// The currently selected car's id (`CACar.carId`), empty when no car
    /// is bound yet.
    var carId: String = ""

    /// Decodes `car.funCode` into feature flags. Deliberately still reads
    /// through `ciPick` rather than the typed `CACar.funCode` (`String?`)
    /// contract field - see the identical reasoning kept from round 2 in
    /// AppStore.swift's header note: the backend has been observed to send
    /// this field as either a JSON string or an already-nested object, and
    /// `CarFeatures.init` is the one place that tolerates both shapes.
    var carFeatures: CarFeatures? {
        CarFeatures(funCode: car.flatMap { ciPick($0, ["funCode", "FunCode"]) })
    }

    /// 新能源车在 funCode 里有独立的 `remoteBaseControl_XNY` 能力组；
    /// 两组同名开关互相矛盾时，按车型选对应的那一组。
    var isNEV: Bool {
        (ciNumber(car, ["isNev", "IsNev"]) ?? 0) != 0
    }

    /// Cumulative mileage the app has observed, persisted locally so it
    /// survives a cold start before the first `control` response arrives.
    var observedTotalMileage: Int =
        UserDefaults.standard.integer(forKey: "carkeeper_total_mileage")
    var totalMileage: Int {
        get { observedTotalMileage }
        set {
            observedTotalMileage = newValue
            UserDefaults.standard.set(newValue, forKey: "carkeeper_total_mileage")
        }
    }

    /// Mileage at the last service, as entered locally by the user.
    /// The key itself lives in the Models layer (MaintenanceConstants),
    /// so neither Models nor this store depends on the coordinator for it.
    var observedLastServiceMileage: Int =
        UserDefaults.standard.integer(forKey: MaintenanceConstants.lastServiceMileageKey)
    var lastServiceMileage: Int {
        get { observedLastServiceMileage }
        set {
            observedLastServiceMileage = newValue
            UserDefaults.standard.set(newValue, forKey: MaintenanceConstants.lastServiceMileageKey)
        }
    }

    /// Selects car at `idx`, updates identity + persists the choice.
    /// Pure state change only - does NOT clear other stores' caches or
    /// trigger a refetch; `AppStore.selectCar(_:)` (the coordinator) does
    /// that afterwards, since invalidating every other domain's cache on a
    /// car switch is a cross-store effect this store has no business doing
    /// on its own.
    @discardableResult
    func select(_ idx: Int) -> String? {
        guard cars.indices.contains(idx) else { return nil }
        let c = cars[idx]
        let newId = CACar(FlexObject(c))?.carId ?? ""
        car = c
        carId = newId
        UserDefaults.standard.set(newId, forKey: AppStore.selectedCarIdKey)
        return newId
    }

    /// Same computation as round 2's `VM.maintenancePlan`, just reached via
    /// the store that owns `car` instead of a bare `VM.maintenancePlan(car,
    /// control)` call at every Feature call site. Takes `control` as a
    /// parameter (the raw "control" cache dict) rather than reading
    /// `ControlStore.cache` directly - see the file header note.
    func maintenancePlan(control: [String: Any]?) -> VM.MaintenancePlan? {
        VM.maintenancePlan(car, control)
    }
}
