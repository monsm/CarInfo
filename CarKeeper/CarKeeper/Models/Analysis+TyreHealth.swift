import Foundation

// MARK: - Round 11 addition (data-mining pass)
//
// The four real tyre-temperature fields (`leftFrontTireTemperature` /
// `rightFrontTireTemperature` / `leftRearTireTemperature` /
// `rightRearTireTemperature`, `NetworkContracts.swift`) have been parsed
// since round 6 and fed into `VM.tyreStatus` (`ViewModels+Control.swift`)
// - but the only thing that function ever does with them is
// `tempRange` (a plain "min ~ max ℃" string) and per-tyre display values.
// Nothing project-wide ever compared one tyre's temperature against the
// others, even though an abnormal left/right or front/rear gap - not the
// absolute temperature, which mostly tracks ambient weather - is the
// actual signal worth a driver's attention (a dragging brake or an
// under-inflated tyre runs hotter than its neighbours).
//
// Real-log validation (changan_net_log_20260922.log, `getControlStatus`):
// `leftFrontTireTemperature=68`, `rightFrontTireTemperature=67`,
// `leftRearTireTemperature=69`, `rightRearTireTemperature=67` (all °C).
// Max pairwise diff = 69 - 67 = 2°C → comfortably inside the "ok" band
// below, consistent with this being an otherwise-healthy sample (no tyre
// pressure-warning flags set in the same payload).
struct TyreAsymmetry {
    let maxDiffC: Double
    let hottestLabel: String
    /// AN.OK / AN.WARN / AN.BAD.
    let cls: String
    let headline: String
}

extension AN {
    /// Thresholds are a heuristic (no OEM spec for this was found in the
    /// log or in this project's own docs, same caveat as
    /// `cellConsistencyScore`): <5°C ok, 5-10°C watch, ≥10°C flagged.
    static func tyreAsymmetry(lf: Double?, rf: Double?, lr: Double?, rr: Double?) -> TyreAsymmetry? {
        let labeled: [(label: String, value: Double)] = [
            ("左前", lf), ("右前", rf), ("左后", lr), ("右后", rr)
        ].compactMap { label, v in v.map { (label, $0) } }
        guard labeled.count >= 2,
              let hi = labeled.max(by: { $0.value < $1.value }),
              let lo = labeled.min(by: { $0.value < $1.value }) else { return nil }
        let diff = hi.value - lo.value

        let cls: String
        let headline: String
        switch diff {
        case ..<5:
            cls = AN.OK
            headline = "四轮胎温均衡"
        case 5..<10:
            cls = AN.WARN
            headline = "\(hi.label)轮偏热 \(String(format: "%.1f", diff))℃"
        default:
            cls = AN.BAD
            headline = "\(hi.label)轮明显偏热 \(String(format: "%.1f", diff))℃，建议检查制动与胎压"
        }
        return TyreAsymmetry(maxDiffC: diff, hottestLabel: hi.label, cls: cls, headline: headline)
    }
}
