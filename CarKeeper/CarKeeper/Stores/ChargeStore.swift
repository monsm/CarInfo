import Foundation
import Observation

// MARK: - Round 3 note — see VehicleStore.swift for the split rationale.
//
// `ChargeStore` owns everything about the charge/energy domain that used
// to be top-level `AppStore` state: the raw "charge" response cache, the
// locally-recorded SOC/range history used for the trend charts, and the
// `isCharging` derived flag. `VM.energy`/`VM.chargePowerKW` stay exactly
// as they were (pure functions in Models, taking the raw dicts as
// parameters) - this store just owns the storage that used to sit
// directly on `AppStore` and exposes the one derived boolean that used to
// be an `AppStore` computed property.
@MainActor
@Observable
final class ChargeStore {

    /// Raw "charge" response (`getCharge`, see `CAChargeInfo` in
    /// NetworkContracts.swift). Written by `AppStore.saveCache(_:)`.
    var cache: [String: Any]? = nil

    /// Locally-recorded SOC/range samples, deduped to at most one per
    /// minute, capped at 20 - identical behavior to what used to live on
    /// `AppStore`.
    var energyHistory: [AppStore.EnergyRecord] = []

    func recordEnergySnapshot(soc: Int, rangeKm: Int) {
        let recent = energyHistory.filter { Date().timeIntervalSince($0.timestamp) < 60 }
        guard recent.isEmpty else { return }
        energyHistory.append(AppStore.EnergyRecord(timestamp: Date(), soc: soc, range: rangeKm))
        if energyHistory.count > 20 { energyHistory = Array(energyHistory.suffix(20)) }
    }

    /// Same gate + field as the old `AppStore.isCharging`: the gate still
    /// looks at raw-dict presence (not the typed struct's optionality) to
    /// preserve the exact pre-existing "empty dict" edge-case behavior
    /// documented in round 2's summary (section 2.1, point 1).
    var isCharging: Bool {
        guard cache != nil else { return false }
        let typedCharge = CAChargeInfo(FlexObject(cache))
        return ChargingState(raw: typedCharge?.chrgStatus).isCharging
    }
}
