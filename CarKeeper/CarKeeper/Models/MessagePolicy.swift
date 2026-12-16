import Foundation

enum MessagePolicy {
    static let days = 30
    static let sliceDays = 7
    static let cap = 2000

    static func windows(days: Int, sliceDays: Int = MessagePolicy.sliceDays,
                        now: Date = Date()) -> [(start: Date, end: Date)] {
        let spanSeconds = Double(max(1, days)) * 24 * 3600
        let sliceSeconds = Double(max(1, sliceDays)) * 24 * 3600
        let floorDate = now.addingTimeInterval(-spanSeconds)
        var out: [(start: Date, end: Date)] = []
        var end = now
        while end > floorDate {
            let start = max(end.addingTimeInterval(-sliceSeconds), floorDate)
            out.append((start, end))
            end = start
        }
        return out
    }
}
