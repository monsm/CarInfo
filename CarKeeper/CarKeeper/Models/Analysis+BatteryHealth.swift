import Foundation

// MARK: - Round 11 addition (data-mining pass)
//
// `nevChargeSystemVoltageDtoList[].batteryVoltage` has been parsed since
// round 2 (`NetworkContracts.swift` → `CANevVoltageGroup`) and shown as a
// bar chart with min/max/diff since round 6 (`Analysis+Battery.swift`'s
// `batteryModel(_:)` → `BatteryModel.cellStats`, rendered at the time in
// `ChargeView.consistency(_:)` - round 15 split that function into
// `ChargeView.healthSummary(_:)` (keeps the score below) and
// `BatteryDetailView.rawConsistency(_:)` (keeps this raw chart)). That chart is still just 88 raw numbers
// plus "压差 0.023V" - a professional battery-consistency read, not a
// consumer-legible one. This file adds the missing step: turn the same
// array into a standard-deviation-based "cell health score" a non-expert
// can read, and (via `CellHealthHistoryStore`) a trend of that score over
// time instead of only "right now".
//
// Real-log validation (changan_net_log_20260922.log, `getControlStatus`,
// `nevChargeSystemVoltageDtoList[0].batteryVoltage`, 88 values): extracted
// with a Python regex and run through `statistics.pstdev` during this
// round's investigation -
//   count = 88, min = 3.800V, max = 3.823V (matches the already-shown
//   `maxVoltageBattery`/`minVoltageBattery` = 3.823/3.800, diff 0.023V),
//   mean ≈ 3.8164V, population stdev ≈ 0.00437V (4.4mV),
//   coefficient of variation ≈ 0.1145%, 5 of 88 cells more than 2×stdev
//   from the mean.
// That sample is a healthy pack (it already classifies as "ok" under the
// existing 0.05V-diff warn threshold in `AN.batteryDomain`), so the score
// formula below is calibrated so a CV of ~0.11% lands solidly in "优秀" -
// see `cellConsistencyScore`'s doc comment for the exact thresholds.
struct CellConsistencyScore {
    /// 0...100, higher is healthier.
    let score: Int
    /// 优秀 / 良好 / 一般 / 需关注 - consumer-facing grade label.
    let grade: String
    /// AN.OK / AN.WARN / AN.BAD, for `TokensPalette.statusColor`.
    let cls: String
    /// Population standard deviation of the cell-voltage array, in mV.
    let stdevMV: Double
    /// Coefficient of variation (stdev / mean), as a percentage.
    let cvPercent: Double
    /// Count of cells further than 2×stdev from the pack mean.
    let watchCount: Int
    let sampleCount: Int
}

extension AN {
    /// `bars` is `BatteryModel.cellStats.bars` - already the full,
    /// un-decimated cell-voltage array for any pack with ≤128 cells
    /// (`AN.barsOf`'s downsampling step is `ceil(count/128)`, which is `1`
    /// below that count; this vehicle's real pack has 88 cells, confirmed
    /// in the log, so `bars` here is exactly `batteryVoltage`, not a
    /// resampled approximation).
    ///
    /// Thresholds below are an engineering heuristic this project is
    /// choosing, not a manufacturer spec (none was found in the log or in
    /// any of this project's own docs) - documented here rather than
    /// implied as authoritative:
    ///   CV < 0.3%  → 优秀 (score ≥ 85)
    ///   CV < 0.6%  → 良好 (score ≥ 65)
    ///   CV < 1.0%  → 一般 (score ≥ 45)
    ///   otherwise  → 需关注
    /// plus a flat -10 penalty when more than 10% of cells sit outside
    /// 2×stdev of the mean (a pack can have a low CV overall yet still
    /// carry a handful of genuinely divergent cells worth flagging).
    static func cellConsistencyScore(_ bars: [Double]) -> CellConsistencyScore? {
        guard bars.count >= 4 else { return nil }
        let mean = bars.reduce(0, +) / Double(bars.count)
        guard mean > 0 else { return nil }
        let variance = bars.reduce(0.0) { $0 + ($1 - mean) * ($1 - mean) } / Double(bars.count)
        let stdev = variance.squareRoot()
        let cv = stdev / mean * 100
        let watch = bars.filter { abs($0 - mean) > 2 * stdev }.count

        var score = max(0, min(100, Int((100 - cv * 40).rounded())))
        if Double(watch) / Double(bars.count) > 0.1 {
            score = max(0, score - 10)
        }

        let grade: String
        let cls: String
        switch score {
        case 85...:   grade = "优秀";   cls = AN.OK
        case 65..<85: grade = "良好";   cls = AN.OK
        case 45..<65: grade = "一般";   cls = AN.WARN
        default:      grade = "需关注"; cls = AN.BAD
        }
        return CellConsistencyScore(score: score, grade: grade, cls: cls,
                                     stdevMV: stdev * 1000, cvPercent: cv,
                                     watchCount: watch, sampleCount: bars.count)
    }
}
