@testable import CarKeeperCore
import XCTest

final class BoundaryDTOTests: XCTestCase {
    func testCACarReadsIdentityFields() {
        let car = CACar(FlexObject(["carId": "c1", "carName": "深蓝 S7", "isNev": 1]))
        XCTAssertEqual(car?.carId, "c1")
        XCTAssertEqual(car?.carName, "深蓝 S7")
        XCTAssertEqual(car?.isNev, 1)
    }

    func testCACarIsNilForAnEmptyPayload() {
        XCTAssertNil(CACar(FlexObject([String: Any]())))
    }

    func testCACarAcceptsMixedCaseKeys() {
        let car = CACar(FlexObject(["CarId": "c2", "VIN": "v2"]))
        XCTAssertEqual(car?.carId, "c2")
        XCTAssertEqual(car?.vin, "v2")
    }

    func testCACarReadsStringNumbersAsIntegers() {
        let car = CACar(FlexObject(["isNev": "1"]))
        XCTAssertEqual(car?.isNev, 1)
    }

    func testCAControlStatusReadsOdometerAndSoc() {
        let status = CAControlStatus(FlexObject(["totalOdometer": 12345.6, "soc": "88"]))
        XCTAssertEqual(status?.totalOdometer ?? 0, 12345.6, accuracy: 0.001)
        XCTAssertEqual(status?.soc ?? 0, 88, accuracy: 0.001)
    }

    func testCAControlStatusReadsMotorList() {
        let status = CAControlStatus(FlexObject(["driveMotorData": [["revolutionSpeed": 1200]]]))
        XCTAssertEqual(status?.driveMotorData.count, 1)
        XCTAssertEqual(status?.driveMotorData.first?.revolutionSpeed ?? 0, 1200, accuracy: 0.001)
    }

    func testCAControlStatusFallsBackToMotorData() {
        let status = CAControlStatus(FlexObject(["motorData": [["revolutionSpeed": 900]]]))
        XCTAssertEqual(status?.driveMotorData.first?.revolutionSpeed ?? 0, 900, accuracy: 0.001)
    }

    func testCAControlStatusIsNilForAnEmptyPayload() {
        XCTAssertNil(CAControlStatus(FlexObject([String: Any]())))
    }

    func testCAChargeInfoReadsRangeAndPower() {
        let charge = CAChargeInfo(FlexObject(["remainPower": "66", "remainedPowerMile": 310.5]))
        XCTAssertEqual(charge?.remainPower ?? 0, 66, accuracy: 0.001)
        XCTAssertEqual(charge?.remainedPowerMile ?? 0, 310.5, accuracy: 0.001)
    }

    func testCAChargeInfoReadsChargingPowerAlias() {
        let charge = CAChargeInfo(FlexObject(["chargingPower": 42.5]))
        XCTAssertEqual(charge?.chargPower ?? 0, 42.5, accuracy: 0.001)
    }

    func testCAChargeInfoIsNilForAnEmptyPayload() {
        XCTAssertNil(CAChargeInfo(FlexObject([String: Any]())))
    }
}
