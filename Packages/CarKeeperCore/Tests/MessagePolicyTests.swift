@testable import CarKeeperCore
import XCTest

final class MessagePolicyTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_700_000_000)

    func testThirtyDaysSplitsIntoSevenDayWindows() {
        let windows = MessagePolicy.windows(days: 30, sliceDays: 7, now: now)
        XCTAssertEqual(windows.count, 5)
    }

    func testNewestWindowEndsAtNow() {
        let windows = MessagePolicy.windows(days: 30, sliceDays: 7, now: now)
        XCTAssertEqual(windows.first?.end.timeIntervalSince1970 ?? 0,
                       now.timeIntervalSince1970,
                       accuracy: 0.001)
    }

    func testOldestWindowStartsAtTheSpanFloor() {
        let windows = MessagePolicy.windows(days: 30, sliceDays: 7, now: now)
        let oldest = windows.last?.start.timeIntervalSince1970 ?? 0
        let floor = now.addingTimeInterval(-30 * 24 * 3600).timeIntervalSince1970
        XCTAssertEqual(oldest, floor, accuracy: 0.001)
    }

    func testWindowsAreContiguous() {
        let windows = MessagePolicy.windows(days: 30, sliceDays: 7, now: now)
        for index in 1..<windows.count {
            let previousEnd = windows[index - 1].start.timeIntervalSince1970
            let currentStart = windows[index].start.timeIntervalSince1970
            XCTAssertEqual(currentStart, previousEnd, accuracy: 0.001)
        }
    }

    func testEveryWindowEndsWhereTheNextBegins() {
        let windows = MessagePolicy.windows(days: 30, sliceDays: 7, now: now)
        for index in 1..<windows.count {
            let previousEnd = windows[index - 1].end.timeIntervalSince1970
            let currentEnd = windows[index].end.timeIntervalSince1970
            XCTAssertGreaterThan(previousEnd, currentEnd)
        }
    }

    func testZeroDaysStillYieldsOneWindow() {
        XCTAssertEqual(MessagePolicy.windows(days: 0, now: now).count, 1)
    }

    func testNegativeDaysStillYieldsOneWindow() {
        XCTAssertEqual(MessagePolicy.windows(days: -30, now: now).count, 1)
    }

    func testThreeDaysYieldOneWindow() {
        XCTAssertEqual(MessagePolicy.windows(days: 3, now: now).count, 1)
    }

    func testSliceLongerThanSpanYieldsOneWindow() {
        XCTAssertEqual(MessagePolicy.windows(days: 3, sliceDays: 30, now: now).count, 1)
    }

    func testDefaultSliceIsSevenDays() {
        let windows = MessagePolicy.windows(days: 30, now: now)
        XCTAssertEqual(windows.count, 5)
    }

    func testCapIsTwoThousand() {
        XCTAssertEqual(MessagePolicy.cap, 2000)
    }

    func testProbeIdentityIsItsTitle() {
        let probe = MessageProbe(title: "30 天一段", url: "u", status: 200, bytes: 1,
                                 keys: [], declared: nil, pages: nil, parsed: 0,
                                 newest: nil, oldest: nil, note: "")
        XCTAssertEqual(probe.id, "30 天一段")
    }
}
