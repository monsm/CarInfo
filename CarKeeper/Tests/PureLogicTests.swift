import XCTest
import Foundation
import CoreLocation
@testable import CarKeeper


final class SkyLightTests: XCTestCase {

    private let beijing = CLLocationCoordinate2D(latitude: 40.0, longitude: 116.4)

    private func utc(_ s: String) -> Date {
        ISO8601DateFormatter().date(from: s)!
    }

    func testJuneSolsticeNoonAltitude() {
        let light = SkyLight.now(at: utc("2026-06-21T04:00:00Z"), coordinate: beijing)
        XCTAssertEqual(light.altitude, 73.44, accuracy: 1.2)
    }

    func testDecemberSolsticeNoonAltitude() {
        let light = SkyLight.now(at: utc("2026-12-21T04:00:00Z"), coordinate: beijing)
        XCTAssertEqual(light.altitude, 26.56, accuracy: 1.2)
    }

    func testLocalMidnightIsDark() {
        let light = SkyLight.now(at: utc("2026-06-21T16:00:00Z"), coordinate: beijing)
        XCTAssertLessThan(light.altitude, 0)
        XCTAssertEqual(light.clearSky, 0, accuracy: 0.001)
        XCTAssertFalse(light.isDaylight)
        XCTAssertEqual(light.lamp, 1.0, accuracy: 0.001)
    }

    func testDaylightThresholdMatchesTheDocumentedRule() {
        for hour in 0..<24 {
            let light = SkyLight.now(at: utc(String(format: "2026-03-20T%02d:00:00Z", hour)),
                                     coordinate: beijing)
            XCTAssertEqual(light.isDaylight, light.clearSky >= 150,
                           "小时 \(hour)：isDaylight 与 150 W/m² 的规则不一致")
        }
    }

    func testRangesHoldThroughTheWholeYear() {
        for day in stride(from: 0, to: 365, by: 3) {
            for hour in stride(from: 0, to: 24, by: 3) {
                let t = utc("2026-01-01T00:00:00Z").addingTimeInterval(Double(day * 24 + hour) * 3600)
                let light = SkyLight.now(at: t, coordinate: beijing)
                XCTAssertTrue((-90...90).contains(light.altitude), "高度角 \(light.altitude)")
                XCTAssertTrue((0..<360).contains(light.azimuth), "方位角 \(light.azimuth)")
                XCTAssertGreaterThanOrEqual(light.clearSky, 0)
                XCTAssertTrue((0...1).contains(light.lamp), "车灯 \(light.lamp)")
                XCTAssertTrue((-1...1).contains(light.warmth), "色温 \(light.warmth)")
            }
        }
    }

    func testMidnightSunAboveTheArcticCircle() {
        let svalbard = CLLocationCoordinate2D(latitude: 78.2, longitude: 15.6)
        let light = SkyLight.now(at: utc("2026-06-21T22:00:00Z"), coordinate: svalbard)
        XCTAssertGreaterThan(light.altitude, 0)
    }

    func testPolarNightInDecember() {
        let svalbard = CLLocationCoordinate2D(latitude: 78.2, longitude: 15.6)
        let light = SkyLight.now(at: utc("2026-12-21T11:00:00Z"), coordinate: svalbard)
        XCTAssertLessThan(light.altitude, 0)
        XCTAssertFalse(light.isDaylight)
        XCTAssertEqual(light.lamp, 1.0, accuracy: 0.001)
    }

    func testHourSliderSnapsToTheHour() {
        let now = Date()
        XCTAssertEqual(SkyLight.date(hour: nil, from: now), now)
        let six = SkyLight.date(hour: 6, from: now)
        let cal = Calendar.current
        XCTAssertEqual(cal.component(.hour, from: six), 6)
        XCTAssertEqual(cal.component(.minute, from: six), 0)
    }
}


final class SkyWeatherTests: XCTestCase {

    private let beijing = CLLocationCoordinate2D(latitude: 40.0, longitude: 116.4)
    private func utc(_ s: String) -> Date { ISO8601DateFormatter().date(from: s)! }

    private func weather(cloud: Double, precip: Double = 0, code: Int = 3) -> SkyWeather {
        SkyWeather(cloudCover: cloud, precipitation: precip, temperatureC: 20, code: code,
                   fetchedAt: utc("2026-06-21T04:00:00Z"), latitude: 40.0, longitude: 116.4)
    }

    func testAttenuationMatchesThePrintedFormula() {
        XCTAssertEqual(SkyLight.cloudAttenuation(cloudCover: 0), 1.0, accuracy: 1e-9)
        XCTAssertEqual(SkyLight.cloudAttenuation(cloudCover: 100), 0.25, accuracy: 1e-9)
        XCTAssertEqual(SkyLight.cloudAttenuation(cloudCover: 50), 0.9290, accuracy: 5e-4)
    }

    func testOvercastNoonKeepsAQuarterOfTheClearSkyValue() {
        let noon = utc("2026-06-21T04:00:00Z")
        let clear = SkyLight.now(at: noon, coordinate: beijing)
        let overcast = SkyLight.now(at: noon, coordinate: beijing, weather: weather(cloud: 100))
        XCTAssertEqual(clear.radiation, clear.clearSky, accuracy: 1e-9)
        XCTAssertEqual(overcast.radiation, clear.clearSky * 0.25, accuracy: 0.5)
        XCTAssertEqual(overcast.clearSky, clear.clearSky, accuracy: 1e-9)
    }

    func testMoreCloudsMeansDimmerLightAndBrighterLamps() {
        let noon = utc("2026-06-21T04:00:00Z")
        let thin = SkyLight.now(at: noon, coordinate: beijing, weather: weather(cloud: 0))
        let thick = SkyLight.now(at: noon, coordinate: beijing, weather: weather(cloud: 100))
        XCTAssertLessThan(thick.radiation, thin.radiation)
        XCTAssertGreaterThanOrEqual(thick.lamp, thin.lamp)
        XCTAssertEqual(thin.azimuth, thick.azimuth, accuracy: 1e-9)
        XCTAssertEqual(thin.altitude, thick.altitude, accuracy: 1e-9)
    }

    func testRainAddsGrain() {
        let noon = utc("2026-06-21T04:00:00Z")
        let dry = SkyLight.now(at: noon, coordinate: beijing, weather: weather(cloud: 60))
        let wet = SkyLight.now(at: noon, coordinate: beijing, weather: weather(cloud: 60, precip: 2))
        XCTAssertGreaterThan(wet.grain, dry.grain)
    }

    func testFactsSayClearSkyWhenThereIsNoWeather() {
        let noon = utc("2026-06-21T04:00:00Z")
        let none = SkyLight.now(at: noon, coordinate: beijing)
        XCTAssertNil(none.weather)
        let rows = none.facts(at: noon)
        XCTAssertNil(rows.first { $0.id == "sky" }, "没有天气数据时不该出现云量行")
        XCTAssertEqual(rows.first { $0.id == "rad" }?.label, "晴空辐照度")

        let some = SkyLight.now(at: noon, coordinate: beijing, weather: weather(cloud: 75))
        let rows2 = some.facts(at: noon)
        XCTAssertEqual(rows2.first { $0.id == "sky" }?.value, "75%")
        XCTAssertEqual(rows2.first { $0.id == "wx" }?.value, "阴")
        XCTAssertEqual(rows2.first { $0.id == "rad" }?.label, "全天空辐照度")
    }

    func testRequestURLRoundsCoordinatesAndCarriesNoIdentity() {
        let text = WeatherService.requestURL(latitude: 40.03712345,
                                             longitude: 116.47098765)?.absoluteString ?? ""
        XCTAssertTrue(text.hasPrefix("https://api.open-meteo.com/"), text)
        XCTAssertTrue(text.contains("latitude=40.04"), text)
        XCTAssertTrue(text.contains("longitude=116.47"), text)
        XCTAssertTrue(text.contains("cloud_cover"), text)
        XCTAssertFalse(text.contains("40.03712345"), "精确坐标不得出现在请求里：\(text)")
        XCTAssertFalse(text.contains("116.47098765"), "精确坐标不得出现在请求里：\(text)")
    }

    func testParseReadsTheCurrentBlock() {
        let json = """
        {"latitude":40.04,"current":{"time":"2026-09-22T01:30","interval":900,
         "cloud_cover":75,"precipitation":0.4,"temperature_2m":18.6,"weather_code":61}}
        """.data(using: .utf8)!
        let w = WeatherService.parse(json, latitude: 40.04, longitude: 116.47,
                                     at: utc("2026-09-22T01:31:00Z"))
        XCTAssertEqual(w?.cloudCover, 75)
        XCTAssertEqual(w?.precipitation ?? -1, 0.4, accuracy: 1e-9)
        XCTAssertEqual(w?.code, 61)
        XCTAssertEqual(w?.codeText, "雨")
        XCTAssertEqual(w?.fetchedAt, utc("2026-09-22T01:31:00Z"))
        XCTAssertEqual(w?.ageMinutes(at: utc("2026-09-22T01:46:00Z")) ?? -1, 15.0, accuracy: 1e-9)

        let missing = #"{"latitude":40.04,"current":{"time":"2026-09-22T01:30"}}"#.data(using: .utf8)!
        XCTAssertNil(WeatherService.parse(missing, latitude: 40.04, longitude: 116.47, at: Date()),
                     "缺 cloud_cover / temperature_2m 时必须返回 nil")

        XCTAssertNil(WeatherService.parse(Data("not json".utf8),
                                          latitude: 40.04, longitude: 116.47, at: Date()))
    }

    func testSnapshotDistanceIsMeasuredInMeters() {
        let snapshot = weather(cloud: 50)
        XCTAssertLessThan(
            WeatherService.distanceMeters(from: snapshot,
                                          to: CLLocationCoordinate2D(latitude: 40.005, longitude: 116.4)),
            1_000)
        XCTAssertGreaterThan(
            WeatherService.distanceMeters(from: snapshot,
                                          to: CLLocationCoordinate2D(latitude: 40.09, longitude: 116.4)),
            WeatherService.moveThresholdMeters)
    }
}


final class ChargerClusterTests: XCTestCase {

    private func charger(_ id: String, lat: Double, lon: Double, meters: Double) -> MapCharger {
        MapCharger(id: id,
                   coordinate: CLLocationCoordinate2D(latitude: lat, longitude: lon),
                   name: "站 \(id)",
                   distanceMeters: meters,
                   isEVCharger: true)
    }

    func testEmptyInputProducesNothing() {
        XCTAssertTrue(MapSpineData.clusterChargers([]).isEmpty)
    }

    func testNearbyStationsMergeIntoOne() {
        let out = MapSpineData.clusterChargers([
            charger("a", lat: 40.0, lon: 116.4, meters: 300),
            charger("b", lat: 40.001, lon: 116.4, meters: 400)
        ])
        XCTAssertEqual(out.count, 1)
        XCTAssertEqual(out[0].count, 2)
    }

    func testDistantStationsStaySeparate() {
        let out = MapSpineData.clusterChargers([
            charger("a", lat: 40.0, lon: 116.4, meters: 300),
            charger("b", lat: 40.01, lon: 116.4, meters: 1400)
        ])
        XCTAssertEqual(out.count, 2)
        XCTAssertEqual(out.map(\.count), [1, 1])
    }

    func testClusterCoordinateIsTheCentroid() {
        let out = MapSpineData.clusterChargers([
            charger("a", lat: 40.0, lon: 116.4, meters: 300),
            charger("b", lat: 40.002, lon: 116.4, meters: 500)
        ])
        XCTAssertEqual(out.count, 1)
        XCTAssertEqual(out[0].coordinate.latitude, 40.001, accuracy: 1e-9)
    }

    func testClusterKeepsTheNearestStationAsItsRepresentative() {
        let out = MapSpineData.clusterChargers([
            charger("far", lat: 40.002, lon: 116.4, meters: 900),
            charger("near", lat: 40.0, lon: 116.4, meters: 120)
        ])
        XCTAssertEqual(out.count, 1)
        XCTAssertEqual(out[0].nearest.id, "near")
    }

    func testGreedyGroupingUsesTheCentroidSoChainsDoNotGrowForever() {
        let out = MapSpineData.clusterChargers([
            charger("a", lat: 40.0, lon: 116.4, meters: 100),
            charger("b", lat: 40.0035, lon: 116.4, meters: 200),
            charger("c", lat: 40.007, lon: 116.4, meters: 300)
        ])
        XCTAssertEqual(out.count, 2)
        XCTAssertEqual(out.map(\.count).sorted(), [1, 2])
    }
}


final class MessageWindowTests: XCTestCase {

    private func at(_ s: String) -> Date {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f.date(from: s)!
    }

    func testWindowsTileBackwardsWithoutGaps() {
        let now = at("2026-09-24 12:00:00")
        let w = MessagePolicy.windows(days: 30, sliceDays: 7, now: now)
        XCTAssertEqual(w.count, 5)
        XCTAssertEqual(w[0].end, now)
        for seg in w.prefix(4) {
            XCTAssertEqual(seg.end.timeIntervalSince(seg.start), 7 * 24 * 3600, accuracy: 0.5)
        }
        XCTAssertEqual(w[4].end.timeIntervalSince(w[4].start), 2 * 24 * 3600, accuracy: 0.5)
        for i in 1..<w.count { XCTAssertEqual(w[i].end, w[i - 1].start) }
        XCTAssertEqual(w[4].start, now.addingTimeInterval(-30 * 24 * 3600))
    }

    func testTinyOrNegativeSpanStillReturnsOneWindow() {
        XCTAssertEqual(MessagePolicy.windows(days: 0, now: Date()).count, 1)
        XCTAssertEqual(MessagePolicy.windows(days: -30, now: Date()).count, 1)
        XCTAssertEqual(MessagePolicy.windows(days: 3, now: Date()).count, 1)
        let w = MessagePolicy.windows(days: 3, now: Date())
        XCTAssertGreaterThanOrEqual(w[0].start, Date().addingTimeInterval(-3 * 24 * 3600 - 1))
    }

    func testMergeDedupesAndSortsNewestFirst() {
        let old: [String: Any] = ["stubId": "1:a", "createdAt": "2026-09-04 07:01:55"]
        let new: [String: Any] = ["stubId": "1:b", "createdAt": "2026-09-10 08:00:00"]
        let dupe: [String: Any] = ["stubId": "1:a", "createdAt": "2026-09-04 07:01:55"]
        let merged = APIClient.mergeMessages([[old], [new, dupe]])
        XCTAssertEqual(merged.count, 2)
        XCTAssertEqual(merged.first?["stubId"] as? String, "1:b")
    }

    func testMergeKeepsRowsWithoutIdsAndSortsUndatedLast() {
        let undated: [String: Any] = ["title": "无 id 无时间"]
        let dated: [String: Any] = ["title": "有 id", "id": "77",
                                    "createdAt": "2026-09-01 00:00:00"]
        let merged = APIClient.mergeMessages([[undated, dated]])
        XCTAssertEqual(merged.count, 2)
        XCTAssertEqual(merged.first?["title"] as? String, "有 id")
        XCTAssertEqual(merged.last?["title"] as? String, "无 id 无时间")
    }

    func testMergeCapsTheResult() {
        let many: [[String: Any]] = (0..<(MessagePolicy.cap + 50)).map {
            ["stubId": "s\($0)",
             "createdAt": String(format: "2026-09-%02d 00:00:00", ($0 % 28) + 1)]
        }
        XCTAssertEqual(APIClient.mergeMessages([many]).count, MessagePolicy.cap)
    }
}


final class APIEnvelopeTests: XCTestCase {

    func testTokenExpiredEnvelopeIsDetected() {
        let text = #"{"code":"2","data":"{}","msg":"token expired"}"#
        let env = APIClient.decodeEnvelope(text)
        XCTAssertFalse(env.ok)
        XCTAssertTrue(env.expired)
        XCTAssertEqual(env.code, 2)
    }

    func testSuccessEnvelopeWins() {
        let text = #"{"success":true,"code":0,"data":{"soc":66}}"#
        let env = APIClient.decodeEnvelope(text)
        XCTAssertTrue(env.ok)
        XCTAssertFalse(env.expired)
        XCTAssertEqual((env.data as? [String: Any])?["soc"] as? Int, 66)
    }

    func testSuccessFalseBeatsZeroCode() {
        let text = #"{"success":false,"code":0,"msg":"nope"}"#
        XCTAssertFalse(APIClient.decodeEnvelope(text).ok)
    }

    func testDataAsJSONStringIsDecoded() {
        let text = "{\"code\":0,\"data\":\"[1,2]\"}"
        let env = APIClient.decodeEnvelope(text)
        XCTAssertEqual((env.data as? [Any])?.count, 2)
    }

    func testNonJSONIsFailure() {
        let env = APIClient.decodeEnvelope("<html>oops</html>")
        XCTAssertFalse(env.ok)
        XCTAssertFalse(env.expired)
    }

    func testBusinessCodeTwoWithoutTokenMessageIsNotExpired() {
        let text = #"{"code":"2","data":"{}","msg":"some other error"}"#
        let env = APIClient.decodeEnvelope(text)
        XCTAssertFalse(env.ok)
        XCTAssertFalse(env.expired)
    }

    func testMessageHasMoreOnlyWhenFullPageAndNotLast() {
        // Round 5 arbitration：`short` 用例原来断言 messageHasMore 为 false，
        // 但这正是真实抓包里天天出现的正常分页响应（size:2000 只是请求回显的页
        // 容量上限，不是"本页应有条数"的承诺值）——按服务端明确给出的 last
        // 字段判断，这里应为 true（还有 2 页没取）。
        let more = #"{"data":{"size":20,"numberOfElements":20,"last":false}}"#
        let short = #"{"data":{"size":2000,"numberOfElements":56,"last":false}}"#
        let last = #"{"data":{"size":20,"numberOfElements":20,"last":true}}"#
        XCTAssertTrue(APIClient.messageHasMore(more))
        XCTAssertTrue(APIClient.messageHasMore(short))
        XCTAssertFalse(APIClient.messageHasMore(last))
    }
}


final class PureHelpersTests: XCTestCase {

    func testTriStateTreatsMissingAsUnknown() {
        XCTAssertEqual(AN.triState(nil, on: "正常", off: "异常"), "--")
        XCTAssertEqual(AN.triState(0, on: "正常", off: "异常"), "正常")
        XCTAssertEqual(AN.triState(1, on: "正常", off: "异常"), "异常")
    }

    func testTriStateBool() {
        XCTAssertEqual(AN.triStateBool(nil, on: "开启", off: "关闭"), "--")
        XCTAssertEqual(AN.triStateBool(1, on: "开启", off: "关闭"), "开启")
        XCTAssertEqual(AN.triStateBool(0, on: "开启", off: "关闭"), "关闭")
    }

    func testCardOrderKeepsUserOrderAndAppendsNewCards() {
        let known = ["a", "b", "c", "d"]
        XCTAssertEqual(AppStore.normalizeCardOrder(nil, known: known), known)
        XCTAssertEqual(AppStore.normalizeCardOrder(["c", "a"], known: known), ["c", "a", "b", "d"])
        XCTAssertEqual(AppStore.normalizeCardOrder(["gone", "b"], known: known), ["b", "a", "c", "d"])
    }

    func testHeadingIsNormalizedIntoRange() {
        let cache: [String: Any?] = ["location": ["Heading": 550.4]]
        let deg = VM.headingDegFast(cache)
        XCTAssertGreaterThanOrEqual(deg, 0)
        XCTAssertLessThan(deg, 360)
        XCTAssertEqual(deg, 190.4, accuracy: 0.01)
    }
}


final class MessageFeedTests: XCTestCase {

    func testClassifierTags() {
        XCTAssertEqual(MessageClassifier.classify(title: "电池故障", content: "").tag, "报警")
        XCTAssertEqual(MessageClassifier.classify(title: "车辆熄火", content: "开始充电").tag, "充电")
        XCTAssertEqual(MessageClassifier.classify(title: "位置更新", content: "").tag, "定位")
        XCTAssertEqual(MessageClassifier.classify(title: "普通通知", content: "").tag, "")
    }

    func testResolveBodySkipsNullAndEmpty() {
        let m: [String: Any] = ["content": "null", "detail": "无", "description": "真实内容"]
        XCTAssertEqual(MessageClassifier.resolveBody(m), "真实内容")
        XCTAssertEqual(MessageClassifier.resolveBody([:]), "")
    }

    func testDayKeyParsesBothSeparators() {
        XCTAssertEqual(MessageGrouping.dayKey("2026-09-22 07:08:25"), "2026-09-22")
        XCTAssertEqual(MessageGrouping.dayKey("2026/9/2 01:02:03"), "2026/9/2")
        XCTAssertEqual(MessageGrouping.dayKey("没有日期"), "")
    }

    func testGroupsSortNewestFirstAndPutEarlierLast() {
        let items = [
            MessageItem(id: "a", title: "", body: "", location: "", time: "2026-09-20 10:00:00",
                        plate: "", read: false, tag: "", tagCls: "", coordinate: nil),
            MessageItem(id: "b", title: "", body: "", location: "", time: "2026-09-22 10:00:00",
                        plate: "", read: true, tag: "", tagCls: "", coordinate: nil),
            MessageItem(id: "c", title: "", body: "", location: "", time: "",
                        plate: "", read: false, tag: "", tagCls: "", coordinate: nil)
        ]
        let groups = MessageGrouping.groups(items)
        XCTAssertEqual(groups.map(\.label).last, "更早")
        XCTAssertEqual(groups.last?.items.map(\.id), ["c"])
        XCTAssertEqual(groups.first?.items.map(\.id), ["b"])
        XCTAssertEqual(groups.first?.unread, 0)
    }

    func testDecodePrefersReceiverPlateAndReadsStatus() {
        let m: [String: Any] = [
            "stubId": "s1", "title": "T", "content": "C",
            "createdAt": "2026-09-22 07:08:25",
            "realReceiverId": "id-1", "receiverPlate": "京A*****",
            "readStatus": 1
        ]
        let items = MessageDecoder.decode([m], readSet: [])
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items[0].id, "s1")
        XCTAssertEqual(items[0].plate, "京A*****")
        XCTAssertTrue(items[0].read)
    }

    func testDecodeTreatsNewFlagAsUnread() {
        let m: [String: Any] = ["stubId": "s2", "title": "T", "content": "C",
                                "createdAt": "2026-09-22 07:08:25", "new": true]
        XCTAssertFalse(MessageDecoder.decode([m], readSet: []).first!.read)
        XCTAssertTrue(MessageDecoder.decode([m], readSet: ["s2"]).first!.read)
    }

    // Round 5 arbitration：真实抓包（changan_net_log_20260922.log 第398/425等行）
    // 里事件消息永远同时带 `readStatus:0` 和 `new:false`，且项目自己验证过这些
    // 消息"无未读红点"。`new` 必须优先于 `readStatus` 生效，否则这条用例会被
    // 误判为未读。
    func testDecodeResolvesRealWorldReadStatusNewConflictWithNewWinning() {
        let m: [String: Any] = ["stubId": "s3", "title": "点火信息", "content": "C",
                                "createdAt": "2026-09-22 07:08:25",
                                "readStatus": 0, "new": false]
        XCTAssertTrue(MessageDecoder.decode([m], readSet: []).first!.read,
                      "readStatus:0 与 new:false 同时出现时应以 new 为准，判定为已读/无未读红点")
    }
}


final class AppDomainTests: XCTestCase {

    func testTripRecordComputesKmPerPercent() {
        let open = TripTracker.Open(startTime: Date(timeIntervalSince1970: 0),
                                    startSoc: 80, startLocation: nil,
                                    startMileage: 1000, startAddr: "A")
        let record = TripTracker.makeRecord(open, distanceKm: 60, endSoc: 60,
                                            endLocation: nil, at: Date(timeIntervalSince1970: 3600),
                                            endAddr: "B")
        XCTAssertEqual(record.kmPerPercent ?? -1, 3.0, accuracy: 0.0001)
        XCTAssertEqual(record.distanceKm, 60)
        XCTAssertEqual(record.startAddr, "A")
        XCTAssertEqual(record.endAddr, "B")
    }

    func testTripRecordLeavesKmPerPercentNilWhenSocDidNotDrop() {
        let open = TripTracker.Open(startTime: Date(), startSoc: 50,
                                    startLocation: nil, startMileage: nil, startAddr: "")
        let record = TripTracker.makeRecord(open, distanceKm: 10, endSoc: 50,
                                            endLocation: nil, at: Date(), endAddr: "")
        XCTAssertNil(record.kmPerPercent)
    }

    func testTripKmFallsBackToZero() {
        let open = TripTracker.Open(startTime: Date(), startSoc: 50,
                                    startLocation: nil, startMileage: 2000, startAddr: "")
        XCTAssertEqual(TripTracker.tripKm(open: open, endMileage: 2030), 30)
        XCTAssertEqual(TripTracker.tripKm(open: open, endMileage: 1990), 0)
        XCTAssertEqual(TripTracker.tripKm(open: nil, endMileage: 2030), 0)
    }

    func testParkingDedupeWithin120m() {
        let last = ParkingMark(lat: 30.0, lng: 114.0, time: Date(), address: "")
        XCTAssertTrue(ParkingTracker.shouldSkip(last: last,
                                                new: CLLocationCoordinate2D(latitude: 30.0005, longitude: 114.0)))
        XCTAssertFalse(ParkingTracker.shouldSkip(last: last,
                                                 new: CLLocationCoordinate2D(latitude: 30.02, longitude: 114.0)))
        XCTAssertFalse(ParkingTracker.shouldSkip(last: nil,
                                                 new: CLLocationCoordinate2D(latitude: 30.0, longitude: 114.0)))
    }

    func testCommandHistoryKeepsNewestAndCaps() {
        var list: [CommandRecord] = []
        for i in 0..<60 {
            let e = CommandRecord(cmd: "c", name: "n\(i)", startedAt: Date(),
                                 finishedAt: Date(), success: true, confirmed: true, duration: 1)
            list = CommandHistoryTracker.insert(e, into: list)
        }
        XCTAssertEqual(list.count, CommandHistoryTracker.cap)
        XCTAssertEqual(list.first?.name, "n59")
    }
}


final class TripBuilderTests: XCTestCase {

    private func message(kind: String, id: String, lat: Double, lng: Double, addr: String) -> [String: Any] {
        let jump = "{\"action\":\"INNER_JUMP\",\"uriParams\":{\"gpsTime\":\"2026-09-22 07:08:25\","
            + "\"lat\":\(lat),\"lng\":\(lng),\"addrName\":\"\(addr)\"}}"
        return ["infoTypeId": kind, "stubId": id,
                "createdAt": "2026-09-22 07:08:25", "jumpParam": jump]
    }

    func testEventsDecodeBothKinds() {
        let msgs = [message(kind: "IGNITION", id: "a", lat: 30.0, lng: 114.0, addr: "A"),
                    message(kind: "FLAMEOUT", id: "b", lat: 30.01, lng: 114.0, addr: "B"),
                    ["infoTypeId": "OTHER", "stubId": "c"]]
        let events = TripBuilder.events(from: msgs)
        XCTAssertEqual(events.count, 2)
        XCTAssertTrue(events[0].ignition)
        XCTAssertFalse(events[1].ignition)
        XCTAssertEqual(events[1].addr, "B")
        XCTAssertNotNil(events[0].coordinate)
    }

    func testDisplayTripsPairsAndComputesDistance() {
        let msgs = [message(kind: "IGNITION", id: "a", lat: 30.0, lng: 114.0, addr: "A"),
                    message(kind: "FLAMEOUT", id: "b", lat: 30.01, lng: 114.0, addr: "B")]
        let trips = TripBuilder.displayTrips(from: TripBuilder.events(from: msgs))
        XCTAssertEqual(trips.count, 1)
        XCTAssertGreaterThan(trips[0].distanceKm, 1.0)
        XCTAssertEqual(trips[0].startAddr, "A")
        XCTAssertEqual(trips[0].endAddr, "B")
    }

    func testOpenIgnitionProducesUnfinishedTrip() {
        let msgs = [message(kind: "IGNITION", id: "a", lat: 30.0, lng: 114.0, addr: "A")]
        let trips = TripBuilder.displayTrips(from: TripBuilder.events(from: msgs))
        XCTAssertEqual(trips.count, 1)
        XCTAssertNil(trips[0].endTime)
        XCTAssertEqual(trips[0].distanceKm, 0)
    }

    func testMergePrefersStoredDistanceAndFillsAddresses() {
        let stored = TripLog(startTime: Date(timeIntervalSince1970: 100), endTime: nil,
                             startLocation: nil, endLocation: nil, distanceKm: 5,
                             startSoc: 0, endSoc: 0, kmPerPercent: nil,
                             startAddr: "S", endAddr: "")
        let fromMsg = TripLog(startTime: Date(timeIntervalSince1970: 100), endTime: nil,
                              startLocation: nil, endLocation: nil, distanceKm: 0,
                              startSoc: 0, endSoc: 0, kmPerPercent: nil,
                              startAddr: "M", endAddr: "E")
        let merged = TripBuilder.merge(fromMessages: [fromMsg], stored: [stored])
        XCTAssertEqual(merged.count, 1)
        XCTAssertEqual(merged[0].distanceKm, 5)
        XCTAssertEqual(merged[0].startAddr, "S")
        XCTAssertEqual(merged[0].endAddr, "E")
    }
    func testMergePutsOpenTripsBeforeClosedOnes() {
        let closed = TripLog(startTime: Date(timeIntervalSince1970: 50), endTime: Date(timeIntervalSince1970: 60),
                             startLocation: nil, endLocation: nil, distanceKm: 3,
                             startSoc: 0, endSoc: 0, kmPerPercent: nil)
        let open = TripLog(startTime: Date(timeIntervalSince1970: 100), endTime: nil,
                           startLocation: nil, endLocation: nil, distanceKm: 0,
                           startSoc: 0, endSoc: 0, kmPerPercent: nil)
        let merged = TripBuilder.merge(fromMessages: [open], stored: [closed])
        XCTAssertEqual(merged.first?.startTime.timeIntervalSince1970, 100)
        XCTAssertNil(merged.first?.endTime)
    }
}


final class MapSpineHelpersTests: XCTestCase {

    private func coord(_ lat: Double, _ lng: Double) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: lat, longitude: lng)
    }

    func testSpineTripsSkipsTripsWithoutBothEnds() {
        let withCoords = TripLog(startTime: Date(), endTime: Date(),
                                startLocation: CLLocation(latitude: 30, longitude: 114),
                                endLocation: CLLocation(latitude: 30.01, longitude: 114),
                                distanceKm: 5, startSoc: 80, endSoc: 60,
                                kmPerPercent: nil)
        let noEnds = TripLog(startTime: Date(), endTime: nil,
                            startLocation: nil, endLocation: nil,
                            distanceKm: 0, startSoc: 0, endSoc: 0,
                            kmPerPercent: nil)
        let lines = MapSpineData.spineTrips(from: [withCoords, noEnds])
        XCTAssertEqual(lines.count, 1)
        XCTAssertEqual(lines.first?.distanceKm, 5)
        XCTAssertEqual(lines.first?.startSoc, 80)
    }

    func testSpineHoldsMarksLatestAndDropsNearRecords() {
        let latest = CLLocation(latitude: 30.0, longitude: 114.0)
        let history = [ParkingVisit(location: CLLocation(latitude: 30.0001, longitude: 114.0),
                                    time: Date(), address: "near"),
                       ParkingVisit(location: CLLocation(latitude: 30.05, longitude: 114.0),
                                    time: Date(), address: "far")]
        let holds = MapSpineData.spineHolds(latest: latest, history: history,
                                           lastParkingTime: Date(timeIntervalSince1970: 100))
        XCTAssertEqual(holds.count, 2)
        XCTAssertTrue(holds.first?.isLatest == true)
        // Round 5 arbitration：原来断言取 history.first（数组里最早追加的一条，
        // 这里是 "near"），但 history 是按时间顺序追加到末尾的，最近保存的一条
        // 应该是 history.last（这里是 "far"）。修复 spineHolds 后更新这个断言，
        // 不能让测试继续把"取最旧记录当最新地址"的 bug 固化成"正确行为"。
        XCTAssertEqual(holds.first?.address, "far")
        XCTAssertEqual(holds.last?.address, "far")
    }

    func testSpineHoldsWithNoLatestStillListsHistory() {
        let history = [ParkingVisit(location: CLLocation(latitude: 30, longitude: 114),
                                    time: Date(), address: "A")]
        let holds = MapSpineData.spineHolds(latest: nil, history: history, lastParkingTime: nil)
        XCTAssertEqual(holds.count, 1)
        XCTAssertFalse(holds[0].isLatest)
    }

    func testSpineIssuesUsesCarCoordinateForFailedChips() {
        let good = StatusChip(label: "ok", ok: true, text: "", cls: "ok")
        let bad = StatusChip(label: "刹车", ok: false, text: "异常", cls: "bad")
        let withCar = MapSpineData.spineIssues(car: CLLocation(latitude: 30, longitude: 114),
                                              chips: [good, bad])
        XCTAssertEqual(withCar.count, 1)
        XCTAssertEqual(withCar.first?.title, "刹车 · 异常")
        XCTAssertEqual(withCar.first?.cls, "bad")
        XCTAssertEqual(withCar.first?.coordinate.latitude ?? 0, 30, accuracy: 0.0001)
        XCTAssertEqual(withCar.first?.coordinate.longitude ?? 0, 114, accuracy: 0.0001)
        XCTAssertTrue(MapSpineData.spineIssues(car: nil, chips: [bad]).isEmpty)
    }
}


final class TripBuilderEdgeTests: XCTestCase {

    private func message(kind: String, lat: Double, lng: Double, addr: String) -> [String: Any] {
        let jump = "{\"action\":\"INNER_JUMP\",\"uriParams\":{\"gpsTime\":\"2026-09-22 07:08:25\","
            + "\"lat\":\(lat),\"lng\":\(lng),\"addrName\":\"\(addr)\"}}"
        return ["infoTypeId": kind, "createdAt": "2026-09-22 07:08:25", "jumpParam": jump]
    }

    /// 展示路径历来接受没有 StubId/Id 的事件；解码器不能再把它们丢掉。
    /// 无 id 行会合成「类型-时刻-坐标」内容键，仍可稳定去重。
    func testEventsKeepRowsWithoutId() {
        let events = TripBuilder.events(from: [message(kind: "IGNITION", lat: 30, lng: 114, addr: "A")])
        XCTAssertEqual(events.count, 1)
        XCTAssertTrue(events[0].id.hasPrefix("IGNITION-"))
        XCTAssertTrue(events[0].id.hasSuffix("30.00000,114.00000"))
    }

    func testDisplayTripsPairsIdlessEvents() {
        let msgs = [message(kind: "IGNITION", lat: 30.0, lng: 114.0, addr: "A"),
                    message(kind: "FLAMEOUT", lat: 30.01, lng: 114.0, addr: "B")]
        XCTAssertEqual(TripBuilder.displayTrips(from: TripBuilder.events(from: msgs)).count, 1)
    }

    func testDayLabelTodayUsesConsistentTimeZone() {
        let serverTZ = DateText.serverTimeZone
        let now = Date()
        let key = DateText.shared.string(now, "yyyy-MM-dd", timeZone: serverTZ)
        XCTAssertEqual(MessageGrouping.dayLabel(key, now: now), "今天")
        XCTAssertEqual(MessageGrouping.dayLabel("2026/9/2", now: now), "更早")
    }
}


final class CarFeaturesTests: XCTestCase {

    func testParsesJSONStringAndNestedGroups() {
        let json = "{\"control/remoteBaseControl\":{\"#Statelock\":1,\"#airBtn\":0},"
            + "\"home/newIndex\":{\"#battery\":1,"
            + "\"batteryChargeDischargeP13\":{\"#chargeDischargeInfo\":0}}}"
        let f = CarFeatures(funCode: json)
        XCTAssertEqual(f?.isOn("#Statelock", in: "control/remoteBaseControl"), true)
        XCTAssertEqual(f?.isOn("#airBtn", in: "control/remoteBaseControl"), false)
        XCTAssertEqual(f?.isOn("#battery"), true)
        XCTAssertEqual(f?.isOn("#chargeDischargeInfo",
                               in: "home/newIndex/batteryChargeDischargeP13"), false)
        XCTAssertNil(f?.isOn("#missing"))
    }

    func testAcceptsDictionaryAndRejectsEmpty() {
        XCTAssertNotNil(CarFeatures(funCode: ["g": ["#a": 1]]))
        XCTAssertNil(CarFeatures(funCode: nil))
        XCTAssertNil(CarFeatures(funCode: ""))
        XCTAssertNil(CarFeatures(funCode: [String: Any]()))
    }

    func testChargingStateMapping() {
        XCTAssertTrue(ChargingState(raw: "1").isCharging)
        XCTAssertTrue(ChargingState(raw: "2").isCharging)
        XCTAssertFalse(ChargingState(raw: "3").isCharging)
        XCTAssertFalse(ChargingState(raw: nil).isCharging)
        XCTAssertEqual(ChargingState(raw: "3").text, "未在充电")
        XCTAssertEqual(ChargingState(raw: nil).text, "未充电")
        XCTAssertEqual(ChargingState(raw: "1").cls, "ok")
        XCTAssertEqual(ChargingState(raw: "3").cls, "idle")
    }

    private func nevFeatures() -> CarFeatures? {
        CarFeatures(funCode: [
            "control": [
                "remoteBaseControl": ["airBtn": 1, "Statelock": 1, "StateWindow": 0],
                "remoteBaseControl_XNY": ["airBtn": 0, "bbAirBtn": 1, "#StateWindow": 0]
            ]
        ])
    }

    func testCapabilityPrefersGroupMatchingVehicleType() {
        let f = nevFeatures()
        XCTAssertEqual(f?.capability("airBtn", isNEV: true), false)
        XCTAssertEqual(f?.capability("airBtn", isNEV: false), true)
        XCTAssertEqual(f?.capability("bbAirBtn", isNEV: true), true)
        XCTAssertEqual(f?.capability("Statelock", isNEV: true), true)
    }

    func testCapabilityHandlesHashPrefixAndUnknown() {
        let f = nevFeatures()
        XCTAssertEqual(f?.capability("StateWindow", isNEV: false), false)
        XCTAssertEqual(f?.capability("StateWindow", isNEV: true), false)
        XCTAssertNil(f?.capability("notARealKey", isNEV: true))
    }

    func testCommandCapabilityMapsToFunCodeKeys() {
        XCTAssertEqual(CommandCapability.key(for: "LockDoor", isNEV: false), "doorBtn")
        XCTAssertEqual(CommandCapability.key(for: "UnLockDoor", isNEV: false), "doorBtn")
        XCTAssertEqual(CommandCapability.key(for: "FlashLight", isNEV: false), "lightBtn")
        XCTAssertEqual(CommandCapability.key(for: "UpCarCondition", isNEV: false), "statusBtn")
        XCTAssertEqual(CommandCapability.key(for: "OpenAir", isNEV: false), "airBtn")
        XCTAssertEqual(CommandCapability.key(for: "OpenAir", isNEV: true), "bbAirBtn")
        XCTAssertNil(CommandCapability.key(for: "Whistle", isNEV: false))
        XCTAssertNil(CommandCapability.key(for: "RemoteSearchCar", isNEV: false))
    }

    func testCommandCapabilityRespectsExplicitZeroAndAllowsUnknown() {
        let f = CarFeatures(funCode: [
            "control": ["remoteBaseControl": ["doorBtn": 0, "lightBtn": 1]]
        ])
        XCTAssertFalse(CommandCapability.isSupported("LockDoor", features: f, isNEV: false))
        XCTAssertTrue(CommandCapability.isSupported("FlashLight", features: f, isNEV: false))
        XCTAssertTrue(CommandCapability.isSupported("Whistle", features: f, isNEV: false))
        XCTAssertTrue(CommandCapability.isSupported("LockDoor", features: nil, isNEV: false),
                      "能力位未知时应保持放行，不能凭空禁用")
    }
}


final class ChartDownsampleTests: XCTestCase {

    func testLTTBKeepsEndpointsAndBudget() {
        let pts = (0..<1000).map {
            DSTrendChart.Point(t: Date(timeIntervalSince1970: Double($0) * 60),
                               v: sin(Double($0) / 20) * 10)
        }
        let out = DSTrendChart.lttb(pts, threshold: 100)
        XCTAssertEqual(out.count, 100)
        XCTAssertEqual(out.first?.t, pts.first?.t)
        XCTAssertEqual(out.last?.t, pts.last?.t)
        XCTAssertTrue(out.allSatisfy { p in pts.contains { $0.t == p.t && $0.v == p.v } })
    }

    func testLTTBLeavesShortSeriesAlone() {
        let pts = (0..<5).map { DSTrendChart.Point(t: Date(timeIntervalSince1970: Double($0)), v: Double($0)) }
        XCTAssertEqual(DSTrendChart.lttb(pts, threshold: 200).count, 5)
    }
}


final class MessageMergeTests: XCTestCase {

    func testMergeCapsTripEventsAtMessageCap() {
        let n = MessagePolicy.cap + 10
        var batch: [[String: Any]] = []
        for i in 0..<n {
            let stamp = String(format: "2026-01-01 %02d:%02d:%02d", i / 3600, (i / 60) % 60, i % 60)
            batch.append(["InfoTypeId": "IGNITION", "CreatedAt": stamp])
        }
        let merged = APIClient.mergeMessages([batch])
        XCTAssertEqual(merged.count, MessagePolicy.cap)
        let newest = String(format: "2026-01-01 %02d:%02d:%02d",
                            (n - 1) / 3600, ((n - 1) / 60) % 60, (n - 1) % 60)
        XCTAssertEqual(ciString(merged.first, ["CreatedAt"]), newest)
    }

    func testCIPickPrefersExactCaseThenFallsBack() {
        XCTAssertEqual(ciString(["ID": "x"], ["id"]), "x")
        XCTAssertEqual(ciString(["id": "lower", "Id": "exact"], ["Id"]), "exact")
        XCTAssertNil(ciString(["other": 1], ["id"]))
    }
}


final class DeeplinkDestinationTests: XCTestCase {

    func testTripLinksLandOnExpectedSubTabs() {
        XCTAssertEqual(HomeMode.destination(for: .trips).sub, .journeys)
        XCTAssertEqual(HomeMode.destination(for: .parking).sub, .journeys)
        XCTAssertEqual(HomeMode.destination(for: .score).sub, .score)
        XCTAssertEqual(HomeMode.destination(for: .dashboard).sub, .score,
                       "dashboard 是评分页的旧别名，得分内容搬到子标签后仍应落到评分")
        XCTAssertEqual(HomeMode.destination(for: .trips).mode, .trips)
    }
}


final class PaletteContrastTests: XCTestCase {

    func testRelativeLuminanceOrdersByLightness() {
        XCTAssertLessThan(TokensPalette.relativeLuminance(TokensPalette.paper), 1.0001)
        XCTAssertGreaterThan(TokensPalette.relativeLuminance(TokensPalette.ink), -0.0001)
        XCTAssertGreaterThan(TokensPalette.relativeLuminance(TokensPalette.paper),
                             TokensPalette.relativeLuminance(TokensPalette.ink))
    }

    func testContrastRatioMatchesWCAGDefinition() {
        XCTAssertEqual(TokensPalette.contrast(1, 0), 21, accuracy: 0.001)
        XCTAssertEqual(TokensPalette.contrast(0, 1), 21, accuracy: 0.001)
        XCTAssertEqual(TokensPalette.contrast(0.5, 0.5), 1, accuracy: 0.001)
    }

    func testOnColorPicksHighestContrastOption() {
        let dark = TokensPalette.onColor(TokensPalette.ink)
        XCTAssertEqual(dark, TokensPalette.ink, "黑字配白底对比度 21:1，应保留黑字")
        let lightTint = TokensPalette.onColor(TokensPalette.paper)
        XCTAssertEqual(lightTint, TokensPalette.ink, "白字配白底对比度 1，应退化到黑字")
    }

    func testStatusColorsAreTextReadable() {
        let background = TokensPalette.surface
        for cls in ["ok", "warn", "bad", "charge", "acc"] {
            let c = TokensPalette.onColor(TokensPalette.statusColor(cls), on: background)
            XCTAssertGreaterThanOrEqual(TokensPalette.contrast(TokensPalette.relativeLuminance(c),
                                                               TokensPalette.relativeLuminance(background)),
                                        4.5, "状态色 \(cls) 的文字对比度低于 4.5:1")
        }
    }
}


final class EnergyModelTests: XCTestCase {

    func testEnergyDistinguishesMissingSocFromRealZero() {
        let known = VM.energy(["control": ["soc": 0.0, "remainedPowerMile": 100.0]], nil)
        XCTAssertTrue(known.socKnown)
        XCTAssertEqual(known.socPct, 0)
        XCTAssertEqual(known.soc, "0")
        XCTAssertNotEqual(known.socCls, "na")

        let missing = VM.energy([String: Any?](), nil)
        XCTAssertFalse(missing.socKnown)
        XCTAssertEqual(missing.soc, "--")
        XCTAssertEqual(missing.socCls, "na")
        XCTAssertTrue(missing.socWarn.isEmpty)

        let fromCharge = VM.energy(["charge": ["remainPower": "66"]], nil)
        XCTAssertTrue(fromCharge.socKnown)
        XCTAssertEqual(fromCharge.socPct, 66)
    }
}

final class PinLockoutTests: XCTestCase {

    func testPinFailuresLockWithDoublingBackoffAndReset() {
        PinStore.clearFailures()
        XCTAssertEqual(PinStore.lockSecondsRemaining(), 0)
        for _ in 0..<4 {
            XCTAssertEqual(PinStore.recordFailure(), 0)
        }
        XCTAssertEqual(PinStore.recordFailure(), 30)
        XCTAssertGreaterThan(PinStore.lockSecondsRemaining(), 0)
        XCTAssertEqual(PinStore.recordFailure(), 60)
        PinStore.clearFailures()
        XCTAssertEqual(PinStore.failedAttempts, 0)
        XCTAssertEqual(PinStore.lockSecondsRemaining(), 0)
    }
}

final class StoreFeatureTests: XCTestCase {

    func testHistoryStoreSharedRecordsFirstSocAndPowerThenThrottles() {
        let store = HistoryStore.shared
        store.clear()
        store.record(socPct: 66, charging: true, powerKW: 7.2)
        XCTAssertEqual(store.soc.count, 1)
        XCTAssertEqual(store.socSeries(hours: 1).count, 1)
        XCTAssertEqual(store.power.count, 1)
        XCTAssertEqual(store.powerSeries(hours: 1).count, 1)
        store.record(socPct: 66, charging: true, powerKW: 7.3)
        XCTAssertEqual(store.soc.count, 1)
        XCTAssertEqual(store.power.count, 1)
        store.clear()
        XCTAssertTrue(store.soc.isEmpty)
        XCTAssertTrue(store.power.isEmpty)
    }

    func testHistoryStoreKeepsCurvesPerCarAcrossBinds() {
        let store = HistoryStore.shared
        store.clear()
        store.bind(carId: "car-a")
        store.record(socPct: 60, charging: false, powerKW: nil)
        XCTAssertEqual(store.soc.count, 1)
        store.bind(carId: "car-b")
        XCTAssertTrue(store.soc.isEmpty)
        store.record(socPct: 40, charging: false, powerKW: nil)
        store.bind(carId: "car-a")
        XCTAssertEqual(Int(store.soc.first?.v ?? 0), 60)
        store.clear()
    }

    func testCellHealthHistoryStoreSharedRecordsFirstPointThenThrottlesUntilClear() {
        let store = CellHealthHistoryStore.shared
        store.clear()
        store.record(score: 88)
        XCTAssertEqual(store.points.count, 1)
        XCTAssertEqual(store.series(days: 0.01).count, 1)
        store.record(score: 89)
        XCTAssertEqual(store.points.count, 1)
        store.clear()
        XCTAssertTrue(store.points.isEmpty)
        store.record(score: 90)
        XCTAssertEqual(store.points.count, 1)
        XCTAssertEqual(store.points.first?.v, 90)
    }

    func testTyreHistoryStoreSharedRecordsFirstPointThenThrottlesUntilClear() {
        let store = TyreHistoryStore.shared
        store.clear()
        store.record(diffC: 3.25)
        XCTAssertEqual(store.points.count, 1)
        XCTAssertEqual(store.series(days: 0.01).count, 1)
        store.record(diffC: 4.0)
        XCTAssertEqual(store.points.count, 1)
        store.clear()
        XCTAssertTrue(store.points.isEmpty)
        store.record(diffC: 2.5)
        XCTAssertEqual(store.points.count, 1)
        XCTAssertEqual(store.points.first?.v, 2.5)
    }

    func testControlPendingStoreRoundTripsAndClears() {
        let pending = PendingCommand(taskId: "task-feature-1", cmd: "OpenAir",
                                     name: "开启空调", startedAt: "2026-12-15 09:00:00",
                                     carId: "car-feature-1")
        ControlPendingStore.clear()
        ControlPendingStore.save(pending)
        let loaded = ControlPendingStore.load()
        XCTAssertEqual(loaded?.taskId, pending.taskId)
        XCTAssertEqual(loaded?.cmd, pending.cmd)
        XCTAssertEqual(loaded?.name, pending.name)
        XCTAssertEqual(loaded?.startedAt, pending.startedAt)
        XCTAssertEqual(loaded?.carId, pending.carId)
        ControlPendingStore.clear()
        XCTAssertNil(ControlPendingStore.load())
    }

    func testControlPendingStoreLoadReturnsNilAfterClear() {
        ControlPendingStore.clear()
        XCTAssertNil(ControlPendingStore.load())
        ControlPendingStore.save(PendingCommand(taskId: "task-feature-2", cmd: "LockDoor",
                                                name: "锁车", startedAt: "2026-12-15 09:05:00",
                                                carId: "car-feature-2"))
        XCTAssertEqual(ControlPendingStore.load()?.taskId, "task-feature-2")
        ControlPendingStore.clear()
        XCTAssertNil(ControlPendingStore.load())
    }

    func testAppStoreNormalizeCardOrderDeduplicatesSavedDuplicateCards() {
        let known = ["a", "b", "c", "d"]
        XCTAssertEqual(AppStore.normalizeCardOrder(["b", "b", "a"], known: known),
                       ["b", "a", "c", "d"])
    }

    func testAPIClientEnvelopeNumericCodeTwoWithoutTokenMessageIsFailure() {
        let text = #"{"code":2,"data":"{}","msg":"some other error"}"#
        let env = APIClient.decodeEnvelope(text)
        XCTAssertFalse(env.ok)
        XCTAssertFalse(env.expired)
        XCTAssertEqual(env.code, 2)
    }

    func testAPIClientEnvelopeStringZeroCodeIsSuccess() {
        let text = #"{"success":true,"code":"0","data":{"soc":66}}"#
        let env = APIClient.decodeEnvelope(text)
        XCTAssertTrue(env.ok)
        XCTAssertFalse(env.expired)
        XCTAssertEqual(env.code, 0)
        XCTAssertEqual((env.data as? [String: Any])?["soc"] as? Int, 66)
    }

    func testCommandHistoryTrackerInsertKeepsNewestFirstAndTrimsOverflow() {
        var list: [CommandRecord] = []
        for i in 0..<(CommandHistoryTracker.cap + 2) {
            let entry = CommandRecord(cmd: "LockDoor", name: "lock-\(i)",
                                      startedAt: Date(timeIntervalSince1970: Double(i)),
                                      finishedAt: Date(timeIntervalSince1970: Double(i + 1)),
                                      success: true, confirmed: true, duration: 1)
            list = CommandHistoryTracker.insert(entry, into: list)
        }
        XCTAssertEqual(list.count, CommandHistoryTracker.cap)
        XCTAssertEqual(list.first?.name, "lock-\(CommandHistoryTracker.cap + 1)")
        XCTAssertEqual(list.last?.name, "lock-2")
    }
}
