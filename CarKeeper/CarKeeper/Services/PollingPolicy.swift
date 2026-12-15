import Foundation

struct PollingPolicy {
    static let moving: Double = 1.5
    static let movingFullEvery: Int = 10
    static let parkedFloor: Double = 2
    static let parkedCeil: Double = 60
    static let parkedSteps: Int = 5
    static let page: Double = 60
    static let heavy: Double = 300

    static func parkedInterval(zeroStreak: Int) -> Double {
        let steps = min(max(zeroStreak, 0), parkedSteps)
        return min(parkedCeil, parkedFloor * pow(2, Double(steps)))
    }

    static func interval(isOnMap: Bool, isCarMoving: Bool, zeroStreak: Int) -> Double {
        guard isOnMap else { return page }
        return isCarMoving ? moving : parkedInterval(zeroStreak: zeroStreak)
    }
}
