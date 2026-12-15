import XCTest
@testable import CarKeeperCore

final class FlexObjectTests: XCTestCase {

    func testExactKeyBeatsLowercaseCollision() {
        let o = FlexObject(["Code": "A", "code": "B"])
        XCTAssertEqual(o.string("code"), "A")
    }

    func testLowercaseFallbackMatchesAnyCase() {
        let o = FlexObject(["CARID": "car-1", "Vin": "vin-9"])
        XCTAssertEqual(o.string("carId"), "car-1")
        XCTAssertEqual(o.string("vin"), "vin-9")
    }

    func testStringAcceptsNumbersAndBoolTokens() {
        let o = FlexObject(["a": 2000, "b": 3.5, "c": true])
        XCTAssertEqual(o.string("a"), "2000")
        XCTAssertEqual(o.string("b"), "3.5")
        XCTAssertEqual(o.string("c"), "1")
    }

    func testNumberAcceptsNumericStrings() {
        let o = FlexObject(["a": "2000", "b": "66.5", "c": 12])
        XCTAssertEqual(o.number("a"), 2000)
        XCTAssertEqual(o.number("b"), 66.5)
        XCTAssertEqual(o.number("c"), 12)
    }

    func testIntAcceptsDoubleAndString() {
        let o = FlexObject(["a": 12.9, "b": "286", "c": 7])
        XCTAssertEqual(o.int("a"), 12)
        XCTAssertEqual(o.int("b"), 286)
        XCTAssertEqual(o.int("c"), 7)
    }

    func testBoolAcceptsRealWordTokens() {
        let o = FlexObject(["a": "true", "b": "authed", "c": "0", "d": "none", "e": "maybe"])
        XCTAssertEqual(o.bool("a"), true)
        XCTAssertEqual(o.bool("b"), true)
        XCTAssertEqual(o.bool("c"), false)
        XCTAssertEqual(o.bool("d"), false)
        XCTAssertNil(o.bool("e"))
    }

    func testNullIsTreatedAsMissing() {
        let o = FlexObject(["a": NSNull(), "CarID": NSNull()] as [String: Any])
        XCTAssertNil(o.string("a"))
        XCTAssertNil(o.string("carid"))
        XCTAssertNil(o.string("carId"))
    }

    func testMissingKeyStaysNil() {
        let o = FlexObject(["other": 1])
        XCTAssertNil(o.string("missing"))
        XCTAssertNil(o.number("missing"))
        XCTAssertNil(o.bool("missing"))
        XCTAssertEqual(o.array("missing").count, 0)
        XCTAssertNil(o.object("missing"))
        XCTAssertNil(o.any("missing"))
        XCTAssertEqual(o.doubleArray("missing").count, 0)
    }

    func testNilInitYieldsEmptyObject() {
        let o = FlexObject(nil)
        XCTAssertTrue(o.isEmpty)
        XCTAssertNil(o.string("anything"))
    }

    func testArrayOfObjectsFiltersNonDictionaries() {
        let raw: [Any] = [
            ["num": "1"] as [String: Any],
            "junk",
            42,
            ["num": 2] as [String: Any]
        ]
        let o = FlexObject(["list": raw])
        let arr = o.array("list")
        XCTAssertEqual(arr.count, 2)
        XCTAssertEqual(arr[0].int("num"), 1)
        XCTAssertEqual(arr[1].int("num"), 2)
    }

    func testDoubleArrayDropsNonNumericEntries() {
        let raw: [Any] = ["3.7", 3.8, "bad", 21]
        let o = FlexObject(["v": raw])
        XCTAssertEqual(o.doubleArray("v"), [3.7, 3.8, 21])
    }

    func testObjectReturnsNestedContainer() {
        let o = FlexObject(["air": ["status": "on", "temperature": "22"] as [String: Any]])
        let air = o.object("air")
        XCTAssertEqual(air?.string("status"), "on")
        XCTAssertEqual(air?.int("temperature"), 22)
    }

    func testAliasListTriesInOrder() {
        let o = FlexObject(["HandleStatus": "ok"])
        XCTAssertEqual(o.string("handleStatus", "Status", "status"), "ok")
        let o2 = FlexObject(["status": 2])
        XCTAssertEqual(o2.int("handleStatus", "Status", "status"), 2)
    }

    func testFromAnyBuildsOrRejects() {
        let dict: [String: Any] = ["k": "v"]
        XCTAssertNotNil(FlexObject.from(dict))
        XCTAssertNil(FlexObject.from("text"))
        XCTAssertNil(FlexObject.from(nil))
        XCTAssertNil(FlexObject.from([1, 2] as [Any]))
    }
}
