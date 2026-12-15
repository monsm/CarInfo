@testable import CarKeeperCore
import XCTest

final class FlexObjectTests: XCTestCase {

    func testExactKeyWinsOverCaseInsensitiveMatch() {
        let obj = FlexObject(["Code": "A", "code": "B"])
        XCTAssertEqual(obj.string("code"), "B")
    }

    func testCaseInsensitiveFallbackPicksDeterministicKey() {
        let obj = FlexObject(["CARID": "car-1", "carid": "car-2"])
        XCTAssertEqual(obj.string("carId"), "car-1")
        let reversed = FlexObject(["carid": "car-2", "CARID": "car-1"])
        XCTAssertEqual(reversed.string("carId"), "car-1")
    }

    func testLowercaseFallbackMatchesAnyCase() {
        let obj = FlexObject(["CARID": "car-1", "Vin": "vin-9"])
        XCTAssertEqual(obj.string("carId"), "car-1")
        XCTAssertEqual(obj.string("vin"), "vin-9")
    }

    func testStringAcceptsNumbersAndBoolTokens() {
        let obj = FlexObject(["a": 2000, "b": 3.5, "c": true])
        XCTAssertEqual(obj.string("a"), "2000")
        XCTAssertEqual(obj.string("b"), "3.5")
        XCTAssertEqual(obj.string("c"), "1")
    }

    func testNumberAcceptsNumericStrings() {
        let obj = FlexObject(["a": "2000", "b": "66.5", "c": 12])
        XCTAssertEqual(obj.number("a"), 2000)
        XCTAssertEqual(obj.number("b"), 66.5)
        XCTAssertEqual(obj.number("c"), 12)
    }

    func testIntAcceptsDoubleAndString() {
        let obj = FlexObject(["a": 12.9, "b": "286", "c": 7])
        XCTAssertEqual(obj.int("a"), 12)
        XCTAssertEqual(obj.int("b"), 286)
        XCTAssertEqual(obj.int("c"), 7)
    }

    func testBoolAcceptsRealWordTokens() {
        let obj = FlexObject(["a": "true", "b": "authed", "c": "0", "d": "none", "e": "maybe"])
        XCTAssertEqual(obj.bool("a"), true)
        XCTAssertEqual(obj.bool("b"), true)
        XCTAssertEqual(obj.bool("c"), false)
        XCTAssertEqual(obj.bool("d"), false)
        XCTAssertNil(obj.bool("e"))
    }

    func testNullIsTreatedAsMissing() {
        let obj = FlexObject(["a": NSNull(), "CarID": NSNull()] as [String: Any])
        XCTAssertNil(obj.string("a"))
        XCTAssertNil(obj.string("carid"))
        XCTAssertNil(obj.string("carId"))
    }

    func testMissingKeyStaysNil() {
        let obj = FlexObject(["other": 1])
        XCTAssertNil(obj.string("missing"))
        XCTAssertNil(obj.number("missing"))
        XCTAssertNil(obj.bool("missing"))
        XCTAssertEqual(obj.array("missing").count, 0)
        XCTAssertNil(obj.object("missing"))
        XCTAssertNil(obj.any("missing"))
        XCTAssertEqual(obj.doubleArray("missing").count, 0)
    }

    func testNilInitYieldsEmptyObject() {
        let obj = FlexObject(nil)
        XCTAssertTrue(obj.isEmpty)
        XCTAssertNil(obj.string("anything"))
    }

    func testArrayOfObjectsFiltersNonDictionaries() {
        let raw: [Any] = [
            ["num": "1"] as [String: Any],
            "junk",
            42,
            ["num": 2] as [String: Any]
        ]
        let obj = FlexObject(["list": raw])
        let arr = obj.array("list")
        XCTAssertEqual(arr.count, 2)
        XCTAssertEqual(arr[0].int("num"), 1)
        XCTAssertEqual(arr[1].int("num"), 2)
    }

    func testDoubleArrayDropsNonNumericEntries() {
        let raw: [Any] = ["3.7", 3.8, "bad", 21]
        let obj = FlexObject(["v": raw])
        XCTAssertEqual(obj.doubleArray("v"), [3.7, 3.8, 21])
    }

    func testObjectReturnsNestedContainer() {
        let obj = FlexObject(["air": ["status": "on", "temperature": "22"] as [String: Any]])
        let air = obj.object("air")
        XCTAssertEqual(air?.string("status"), "on")
        XCTAssertEqual(air?.int("temperature"), 22)
    }

    func testAliasListTriesInOrder() {
        let obj = FlexObject(["HandleStatus": "ok"])
        XCTAssertEqual(obj.string("handleStatus", "Status", "status"), "ok")
        let obj2 = FlexObject(["status": 2])
        XCTAssertEqual(obj2.int("handleStatus", "Status", "status"), 2)
    }

    func testFromAnyBuildsOrRejects() {
        let dict: [String: Any] = ["k": "v"]
        XCTAssertNotNil(FlexObject.from(dict))
        XCTAssertNil(FlexObject.from("text"))
        XCTAssertNil(FlexObject.from(nil))
        XCTAssertNil(FlexObject.from([1, 2] as [Any]))
    }
}
