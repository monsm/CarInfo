import XCTest
@testable import CarKeeperCore


final class DriveScoreTests: XCTestCase {

    func testPercentModeUsesMedianBaseline() {
        let s = DriveScore(percents: [10, 12, 14])
        XCTAssertEqual(s.baseline, 12.0)
    }

    func testEfficiencyPointsClampToRange() {
        XCTAssertEqual(DriveScore.efficiencyPoints(30, baseline: 15), 100)
        XCTAssertEqual(DriveScore.efficiencyPoints(10.5, baseline: 15), 0)
        XCTAssertEqual(DriveScore.efficiencyPoints(30, baseline: 15) >= 0, true)
    }

    func testEmptyInputsProduceNoScore() {
        let s = DriveScore(percents: [])
        XCTAssertNil(s.overall)
        XCTAssertNil(s.grade)
    }
}


final class BodyStateTests: XCTestCase {

    func testNilOrEmptyControlProducesNoState() {
        XCTAssertNil(BodyState(control: nil))
        XCTAssertNil(BodyState(control: [:]))
    }

    func testClosedAndLockedDoorsAreOK() {
        let state = BodyState(control: [
            "LeftFrontDoor": 0, "LeftFrontDoorLock": 0
        ])
        XCTAssertEqual(state?.doorRows.count, 1)
        XCTAssertEqual(state?.doorRows.first?.value, "已关 · 已锁")
        XCTAssertEqual(state?.doorRows.first?.cls, "ok")
        XCTAssertEqual(state?.summary, "全部正常")
    }

    func testOpenDoorIsAbnormal() {
        let state = BodyState(control: ["LeftFrontDoor": 1, "LeftFrontDoorLock": 0])
        XCTAssertEqual(state?.doorRows.first?.cls, "bad")
        XCTAssertEqual(state?.summary, "1 项异常")
        XCTAssertEqual(state?.cls, "bad")
    }

    func testWindowDegreeAndLampAndHood() {
        let state = BodyState(control: [
            "LeftAnteriorWindowDegree": 30, "LowBeam": 1, "Hood": 1
        ])
        XCTAssertEqual(state?.windowRows.first?.value, "开启 30°")
        XCTAssertEqual(state?.windowRows.first?.cls, "bad")
        XCTAssertEqual(state?.lampRows.first?.value, "亮")
        XCTAssertEqual(state?.extraRows.first?.label, "引擎盖")
        XCTAssertEqual(state?.extraRows.first?.cls, "bad")
        XCTAssertEqual(state?.summary, "2 项异常")
    }

    func testOnlyLampsStillGetsSummary() {
        let state = BodyState(control: ["HighBeam": 0])
        XCTAssertEqual(state?.lampRows.first?.value, "灭")
        XCTAssertEqual(state?.summary, "全部正常")
    }

    func testUnsupportedWindowsDoNotCountAsAbnormal() {
        let state = BodyState(control: [
            "LeftAnteriorWindowDegree": 30
        ], windowsSupported: false)
        XCTAssertEqual(state?.windowRows.first?.cls, "bad")
        XCTAssertEqual(state?.summary, "--",
                       "车窗能力位为 0 时，摘要不应把车窗异常计入")
        XCTAssertEqual(state?.cls, "ok")
    }

    func testSupportedWindowsStillCountAsAbnormal() {
        let state = BodyState(control: [
            "LeftAnteriorWindowDegree": 30
        ], windowsSupported: true)
        XCTAssertEqual(state?.summary, "1 项异常")
        XCTAssertEqual(state?.cls, "bad")
    }

    func testDoorAbnormalCountsEvenWhenWindowsUnsupported() {
        let state = BodyState(control: [
            "LeftFrontDoor": 1, "LeftAnteriorWindowDegree": 30
        ], windowsSupported: false)
        XCTAssertEqual(state?.summary, "1 项异常")
        XCTAssertEqual(state?.cls, "bad")
    }

    func testNoLampRowsWithoutLampData() {
        let state = BodyState(control: ["LeftFrontDoor": 0])
        XCTAssertEqual(state?.lampRows.count, 0,
                       "没有灯光字段时不该凭空造出灯光行")
        XCTAssertEqual(state?.summary, "全部正常")
    }

    func testLampRowAppearsWhenOnlyAlternateKeyExists() {
        let state = BodyState(control: ["FrontFoglamp": 1])
        XCTAssertEqual(state?.lampRows.count, 1)
        XCTAssertEqual(state?.lampRows.first?.label, "前雾灯")
        XCTAssertEqual(state?.lampRows.first?.value, "亮")
    }
}

final class CommandOutcomeTests: XCTestCase {

    func testConfirmedStatesSplitBySuccess() {
        XCTAssertEqual(CommandOutcome(success: true, confirmed: true), .confirmedSuccess)
        XCTAssertEqual(CommandOutcome(success: false, confirmed: true), .confirmedFailure)
    }

    func testUnconfirmedWinsOverSuccess() {
        XCTAssertEqual(CommandOutcome(success: true, confirmed: false), .unconfirmed)
        XCTAssertEqual(CommandOutcome(success: false, confirmed: false), .unconfirmed)
    }
}

final class PollingPolicyTests: XCTestCase {

    func testParkedIntervalDoublesThenClamps() {
        XCTAssertEqual(PollingPolicy.parkedInterval(zeroStreak: 0), 2)
        XCTAssertEqual(PollingPolicy.parkedInterval(zeroStreak: 1), 4)
        XCTAssertEqual(PollingPolicy.parkedInterval(zeroStreak: 3), 16)
        XCTAssertEqual(PollingPolicy.parkedInterval(zeroStreak: 5), 60)
        XCTAssertEqual(PollingPolicy.parkedInterval(zeroStreak: 99), 60)
    }

    func testOffMapPinsPageCadence() {
        XCTAssertEqual(PollingPolicy.interval(isOnMap: false, isCarMoving: true, zeroStreak: 0), 60)
    }

    func testOnMapMovingUsesObservedCadence() {
        XCTAssertEqual(PollingPolicy.interval(isOnMap: true, isCarMoving: true, zeroStreak: 4), 1.5)
    }

    func testOnMapParkedBacksOff() {
        XCTAssertEqual(PollingPolicy.interval(isOnMap: true, isCarMoving: false, zeroStreak: 2), 8)
    }
}
