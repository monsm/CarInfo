import Foundation
import Observation

// MARK: - Round 3 note — see VehicleStore.swift for the split rationale.
//
// `HealthStore` is the thinnest of the six: the health-check domain never
// had more top-level `AppStore` state than the raw "check" response cache
// (`AppStore.caches["check"]`) - there was no `AppStore.healthModel` or
// similar computed property to move. This store exists anyway, rather
// than leaving "check" folded into `AppStore` directly, for the same
// reason the other five domains got their own type: `store.health.cache`
// is the health domain's own named storage, not a loose dictionary key
// living on a 600-line God object. `healthModel` is added as a genuine
// new convenience (not present on `AppStore` before this round) so
// `HealthDataView.swift` can read a typed model straight off this store
// instead of threading a raw dict through `VM.healthModel(...)` at the
// call site - one concrete instance of this round's "push strong types
// out to the Features layer" goal (see REFACTOR_SUMMARY.md round 3,
// item 2).
@MainActor
@Observable
final class HealthStore {

    /// Raw "check" response (`getCarCheck`, see `CACheckResult` in
    /// NetworkContracts.swift). Written by `AppStore.saveCache(_:)`.
    var cache: [String: Any]? = nil

    var healthModel: HealthModel? { VM.healthModel(cache) }
}
