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


final class CIPickTests: XCTestCase {

    func testCIPickPrefersExactCaseOverDifferentCase() {
        let dict: [String: Any] = ["id": "lower", "Id": "exact"]
        XCTAssertEqual(ciString(dict, ["Id"]), "exact")
    }

    func testCIPickFallsBackToCaseInsensitiveMatch() {
        let dict: [String: Any] = ["CARID": "car-1"]
        XCTAssertEqual(ciString(dict, ["carId"]), "car-1")
    }

    func testCIPickTreatsNSNullAsMissing() {
        let nullOnly: [String: Any] = ["carId": NSNull()]
        XCTAssertNil(ciString(nullOnly, ["carId"]))
        let upperOnly: [String: Any] = ["CARID": "car-2"]
        XCTAssertEqual(ciString(upperOnly, ["carId"]), "car-2")
    }

    func testCIStringCoercesNumbersViaNSNumberStringValue() {
        let dict: [String: Any] = ["status": 42]
        XCTAssertEqual(ciString(dict, ["status"]), "42")
    }

    func testCINumberAcceptsNumericString() {
        let dict: [String: Any] = ["soc": "66.5"]
        XCTAssertEqual(ciNumber(dict, ["soc"]), 66.5)
    }

    func testCINumberRejectsNonNumericString() {
        let dict: [String: Any] = ["soc": "full"]
        XCTAssertNil(ciNumber(dict, ["soc"]))
    }

    func testCINumberIntTruncatesFractionalDouble() {
        let dict: [String: Any] = ["count": 66.9]
        XCTAssertEqual(ciNumberInt(dict, ["count"]), 66)
    }

    func testCIBoolAcceptsStringOneAndZero() {
        let dict: [String: Any] = ["flagOne": "1", "flagZero": "0"]
        XCTAssertEqual(ciBool(dict, ["flagOne"]), true)
        XCTAssertEqual(ciBool(dict, ["flagZero"]), false)
    }

    func testCIBoolAcceptsNSNumberValues() {
        let dict: [String: Any] = ["on": NSNumber(value: 1), "off": NSNumber(value: 0)]
        XCTAssertEqual(ciBool(dict, ["on"]), true)
        XCTAssertEqual(ciBool(dict, ["off"]), false)
    }

    func testCIBoolRejectsUnrecognizedString() {
        let dict: [String: Any] = ["flag": "authed-later"]
        XCTAssertNil(ciBool(dict, ["flag"]))
    }
}

final class NetworkContractsTests: XCTestCase {

    func testCACarNilForNilAndEmptyDicts() {
        XCTAssertNil(CACar(FlexObject(nil)))
        XCTAssertNil(CACar(FlexObject([:])))
    }

    func testCACarTolerantDecodeAcceptsMixedCaseAndStringNumbers() {
        let dict: [String: Any] = [
            "CARID": "car-1",
            "Vin": "LS6A3E0TEST123456",
            "carName": "电车",
            "isNev": "1",
            "isCaCar": "true",
            "maintainSpaceMileage": "12000.5",
            "ISPRIVACYDRVINGHISTORY": 1
        ]
        let car = CACar(FlexObject(dict))
        XCTAssertEqual(car?.carId, "car-1")
        XCTAssertEqual(car?.vin, "LS6A3E0TEST123456")
        XCTAssertEqual(car?.carName, "电车")
        XCTAssertEqual(car?.isNev, 1)
        XCTAssertEqual(car?.isCaCar, true)
        XCTAssertEqual(car?.maintainSpaceMileage, 12000.5)
        XCTAssertEqual(car?.isPrivacyDrvingHistory, 1)
    }

    func testCACarMissingFieldsStayNil() {
        let car = CACar(FlexObject(["carId": "car-2"]))
        XCTAssertEqual(car?.carId, "car-2")
        XCTAssertNil(car?.vin)
        XCTAssertNil(car?.isNev)
        XCTAssertNil(car?.isCaCar)
    }

    func testCAChargeInfoDecodesStringNumbersAndChargingPowerAlias() {
        let dict: [String: Any] = [
            "chrgStatus": 3,
            "remainPower": "66.5",
            "chargeReservationStatus": "1",
            "remainedPowerMile": 204.25,
            "chargDeltMins": "286",
            "chargingPower": "7.2"
        ]
        let info = CAChargeInfo(FlexObject(dict))
        XCTAssertEqual(info?.chrgStatus, "3")
        XCTAssertEqual(info?.remainPower, 66.5)
        XCTAssertEqual(info?.chargeReservationStatus, 1)
        XCTAssertEqual(info?.remainedPowerMile, 204.25)
        XCTAssertEqual(info?.chargDeltMins, 286)
        XCTAssertEqual(info?.chargPower, 7.2)
    }

    func testCAUserInfoDecodesRealNameAuthedString() {
        let dict: [String: Any] = [
            "userId": "user-1",
            "mobile": "13986240310",
            "realnameAuthed": "true",
            "status": 1
        ]
        let info = CAUserInfo(FlexObject(dict))
        XCTAssertEqual(info?.userId, "user-1")
        XCTAssertEqual(info?.mobile, "13986240310")
        XCTAssertEqual(info?.realnameAuthed, true)
        XCTAssertEqual(info?.status, "1")
    }

    func testCACarLocationKeepsRawHeading() {
        let dict: [String: Any] = ["lng": "114.2323", "lat": 30.52225, "heading": 550.4,
                                   "validGps": "true", "status": "2"]
        let loc = CACarLocation(FlexObject(dict))
        XCTAssertEqual(loc?.lng, 114.2323)
        XCTAssertEqual(loc?.lat, 30.52225)
        XCTAssertEqual(loc?.heading, 550.4)
        XCTAssertEqual(loc?.validGps, true)
        XCTAssertEqual(loc?.status, 2)
    }

    func testCACarPm25DecodesInnnerMisspellingAndNestedLocation() {
        let dict: [String: Any] = [
            "pm25InnnerCarValue": "-1",
            "pm25OuterCarValue": "20.0",
            "vehicleTemperature": "21.5",
            "carLocationResp": ["lng": 114.1, "lat": 30.5] as [String: Any]
        ]
        let pm25 = CACarPm25(FlexObject(dict))
        XCTAssertEqual(pm25?.pm25InnnerCarValue, "-1")
        XCTAssertEqual(pm25?.pm25OuterCarValue, "20.0")
        XCTAssertEqual(pm25?.vehicleTemperature, 21.5)
        XCTAssertEqual(pm25?.carLocationResp?.lng, 114.1)
    }

    func testCAControlStatusDecodesMixedCaseNumbersAndNestedGroups() {
        let dict: [String: Any] = [
            "VIN": "vin-1",
            "CarMode": "2",
            "soc": "66.5",
            "totalOdometer": "12345.5",
            "vehicleSpeed": 12.4,
            "keyAlarm": "1",
            "dcStatus": "1",
            "driveMotorNum": "2",
            "air": ["status": "on", "temperature": "22", "wind": "2"] as [String: Any],
            "driveMotorData": [
                ["num": "1", "state": "on", "revolutionSpeed": "1200.5", "torque": 42] as [String: Any]
            ] as [Any],
            "nevChargeSystemVoltageDtoList": [
                ["childSystemNum": "1", "batteryVoltage": ["3.7", 3.8, "bad"] as [Any]] as [String: Any]
            ] as [Any],
            "nevChargeSystemTemperatureDtoList": [
                ["chargeTemperatureProbeNum": "8", "probeTemperatures": [21, "22.5"] as [Any]] as [String: Any]
            ] as [Any]
        ]
        let status = CAControlStatus(FlexObject(dict))
        XCTAssertEqual(status?.vin, "vin-1")
        XCTAssertEqual(status?.carMode, 2)
        XCTAssertEqual(status?.soc, 66.5)
        XCTAssertEqual(status?.totalOdometer, 12345.5)
        XCTAssertEqual(status?.vehicleSpeed, 12.4)
        XCTAssertEqual(status?.keyAlarm, 1)
        XCTAssertEqual(status?.dcStatus, 1)
        XCTAssertEqual(status?.driveMotorNum, 2)
        XCTAssertEqual(status?.air?.temperature, "22")
        XCTAssertEqual(status?.driveMotorData.first?.revolutionSpeed, 1200.5)
        XCTAssertEqual(status?.nevChargeSystemVoltageDtoList.first?.batteryVoltage, [3.7, 3.8])
        XCTAssertEqual(status?.nevChargeSystemTemperatureDtoList.first?.probeTemperatures, [21, 22.5])
    }

    func testCAControlStatusFallsBackToMotorDataAlias() {
        let dict: [String: Any] = [
            "soc": 50,
            "motorData": [["num": 3, "state": "on"] as [String: Any]] as [Any]
        ]
        let status = CAControlStatus(FlexObject(dict))
        XCTAssertEqual(status?.driveMotorData.count, 1)
        XCTAssertEqual(status?.driveMotorData.first?.num, 3)
    }

    func testCACheckResultDecodesRecursiveDetails() {
        let dict: [String: Any] = [
            "checkHistoryId": "check-1",
            "score": "98.5",
            "normalCount": "5",
            "riskCount": 0,
            "details": [
                ["itemName": "电器系统", "itemCode": "electricSystem", "status": "normal",
                 "child": [["itemName": "安全气囊系统状态", "status": "normal", "detectValue": "0"] as [String: Any]] as [Any]] as [String: Any]
            ] as [Any]
        ]
        let result = CACheckResult(FlexObject(dict))
        XCTAssertEqual(result?.score, 98.5)
        XCTAssertEqual(result?.normalCount, 5)
        XCTAssertEqual(result?.details.first?.itemName, "电器系统")
        XCTAssertEqual(result?.details.first?.child.first?.itemName, "安全气囊系统状态")
        XCTAssertEqual(result?.details.first?.child.first?.detectValue, "0")
    }

    func testCAMessageRowAndTokenRefreshDecodeAliases() {
        let row = CAMessageRow(FlexObject(["id": "m1", "readStatus": "1", "jumpParam": "{}"]))
        XCTAssertEqual(row?.readStatus, 1)
        XCTAssertEqual(row?.jumpParam, "{}")
        let token = CATokenRefreshResult(FlexObject([
            "status_code": "0", "access_token": "a-token", "refresh_token": "r-token",
            "expires_in": "86400"
        ]))
        XCTAssertEqual(token?.statusCode, 0)
        XCTAssertEqual(token?.accessToken, "a-token")
        XCTAssertEqual(token?.refreshToken, "r-token")
        XCTAssertEqual(token?.expiresIn, 86400)
    }

    func testCAEndpointPathsAreStable() {
        XCTAssertEqual(CAEndpoint.userInfo, "/appserver/api/user/getUserInfoByToken")
        XCTAssertEqual(CAEndpoint.myCars, "/appserver/api/car/getMyCars")
        XCTAssertEqual(CAEndpoint.chargeInfo, "/appserver/api/charge/info")
        XCTAssertEqual(CAEndpoint.controlStatus, "/api/car/getControlStatus")
        XCTAssertEqual(CAEndpoint.authRefresh, "/refresh")
    }
}

final class ViewModelPrimitiveTests: XCTestCase {

    func testVMCoreNumberHelpers() {
        XCTAssertEqual(VM.vnum("12.5"), 12.5)
        XCTAssertEqual(VM.vnum(7), 7)
        XCTAssertNil(VM.vnum(""))
        XCTAssertNil(VM.vnum(nil))
        XCTAssertEqual(VM.num("bad"), 0)
        XCTAssertEqual(VM.n0(12.6), "13")
        XCTAssertEqual(VM.n1(12.26), "12.3")
    }

    func testVMTextHelpersTreatNullAndEmptyAsMissing() {
        XCTAssertNil(VM.dash(nil))
        XCTAssertNil(VM.dash(NSNull()))
        XCTAssertNil(VM.dash(""))
        XCTAssertNil(VM.s(nil))
        XCTAssertNil(VM.s(NSNull()))
        XCTAssertEqual(VM.s("x"), "x")
        XCTAssertEqual(VM.s(4), "4")
    }

    func testVMNorm360WrapsNegativeAndOverflowAngles() {
        XCTAssertEqual(VM.norm360(370), 10)
        XCTAssertEqual(VM.norm360(-10), 350)
        XCTAssertEqual(VM.norm360(725), 5)
    }

    func testVMDirectionTextUsesEightCompassPoints() {
        XCTAssertEqual(VM.directionText(0), "正北")
        XCTAssertEqual(VM.directionText(45), "东北")
        XCTAssertEqual(VM.directionText(90), "正东")
        XCTAssertEqual(VM.directionText(180), "正南")
        XCTAssertEqual(VM.directionText(270), "正西")
        XCTAssertEqual(VM.directionText(315), "西北")
        XCTAssertEqual(VM.directionText(360), "正北")
    }

    func testVMControlOutcomeMapsStatusStringsOnly() {
        XCTAssertEqual(VM.controlOutcome(status: "success", handleCode: "ignored"), true)
        XCTAssertEqual(VM.controlOutcome(status: "COMPLETED", handleCode: "ignored"), true)
        XCTAssertEqual(VM.controlOutcome(status: "timeout", handleCode: "ignored"), false)
        XCTAssertNil(VM.controlOutcome(status: "error-later", handleCode: "ignored"))
        XCTAssertNil(VM.controlOutcome(status: "running", handleCode: "ignored"))
    }

    func testVMControlOutcomeTextCoversThreeStates() {
        XCTAssertEqual(VM.controlOutcomeText(true), "执行成功")
        XCTAssertEqual(VM.controlOutcomeText(false), "执行失败")
        XCTAssertEqual(VM.controlOutcomeText(nil), "车端已回执")
    }

    func testVMAntiSentinelRejectsZeroDatesAndTrims() {
        XCTAssertNil(VM.antiSentinel("0000-00-00 00:00:00"))
        XCTAssertEqual(VM.antiSentinel(123), "123")
        XCTAssertEqual(VM.antiSentinel(" 2026-09-22 07:19:28 "), "2026-09-22 07:19:28")
    }

    func testVMParseDateAndServerDateUseServerTimeZone() {
        let parsed = VM.parseDate("2026-09-22 07:19:28")
        XCTAssertNotNil(parsed)
        XCTAssertEqual(parsed.flatMap { DateText.shared.string($0, "yyyy-MM-dd HH:mm:ss", timeZone: DateText.serverTimeZone) },
                       "2026-09-22 07:19:28")
        XCTAssertNotNil(VM.serverDate("2026-09-22 07:19:28.967"))
        XCTAssertNil(VM.serverDate("0001-01-01 00:00:00"))
        XCTAssertNil(VM.parseDate("not-a-date"))
    }

    func testVMMaintenancePlanComputesNextAndRemaining() {
        let plan = VM.MaintenancePlan(current: 12345, last: 10000, interval: 5000, fromServer: true)
        XCTAssertEqual(plan.next, 15000)
        XCTAssertEqual(plan.remaining, 2655)
    }
}

final class TelemetryViewModelTests: XCTestCase {

    func testVMFullTelemetryEmptyCacheProducesNoGroups() {
        XCTAssertTrue(VM.fullTelemetry([:], nil).isEmpty)
    }

    func testVMFullTelemetryBuildsStatusKeyAndPedalGroups() {
        let control: [String: Any] = [
            "carMode": 2,
            "vehicleSpeed": 12.6,
            "ignitionTime": "2026-09-22 07:08:25",
            "keyAlarm": 0,
            "keyLowPower": 1,
            "accPedal": 33.6,
            "brakePedal": 0,
            "shiftPositionStatus": 0,
            "tireTemperatureStatus": 0,
            "dcStatus": 1,
            "dcdcStatusAlarm": 0,
            "powerBatteryStatus": 2,
            "batteryPowerSystemStatus": 3,
            "driveMotorNum": 1,
            "protocolVer": 2,
            "lastLoginTime": "2026-09-22 07:19:28"
        ]
        let car: [String: Any] = [
            "carName": "电车",
            "tserviceStatus": "active",
            "tserviceEndtime": "2027-01-01 00:00:00",
            "isPrivacyDrvingHistory": 1
        ]
        let groups = VM.fullTelemetry(["control": control], car)
        XCTAssertEqual(groups.map(\.title), ["整车状态", "钥匙提醒", "高压与电驱系统", "踏板与换挡", "胎温监测", "车联网与隐私"])
        XCTAssertEqual(groups.first(where: { $0.title == "整车状态" })?.rows.first(where: { $0.label == "实时车速（车端上报）" })?.value, "13 km/h")
        XCTAssertEqual(groups.first(where: { $0.title == "整车状态" })?.rows.first(where: { $0.label == "点火时间" })?.value, "2026-09-22 07:08:25")
        XCTAssertEqual(groups.first(where: { $0.title == "钥匙提醒" })?.rows.first(where: { $0.label == "钥匙电量" })?.value, "电量低，请更换钥匙电池")
        XCTAssertEqual(groups.first(where: { $0.title == "高压与电驱系统" })?.rows.first(where: { $0.label == "动力电池系统状态码" })?.value, "2")
        XCTAssertEqual(groups.first(where: { $0.title == "高压与电驱系统" })?.rows.first(where: { $0.label == "驱动电机数量" })?.value, "1")
        XCTAssertEqual(groups.first(where: { $0.title == "车联网与隐私" })?.rows.first(where: { $0.label == "车联网服务状态" })?.value, "已开通")
        XCTAssertEqual(groups.first(where: { $0.title == "车联网与隐私" })?.rows.first(where: { $0.label == "行程隐私保护" })?.value, "已开启")
        XCTAssertEqual(groups.first(where: { $0.title == "车联网与隐私" })?.rows.first(where: { $0.label == "协议版本" })?.value, "V2.0")
    }
}

final class MD5Tests: XCTestCase {

    func testMD5MatchesRFC1321Vectors() {
        XCTAssertEqual(MD5.hash(""), "D41D8CD98F00B204E9800998ECF8427E")
        XCTAssertEqual(MD5.hash("abc"), "900150983CD24FB0D6963F7D28E17F72")
        XCTAssertEqual(MD5.hash("message digest"), "F96B697D7CB7938D525A2F31AAF161D0")
        XCTAssertEqual(MD5.hash("abcdefghijklmnopqrstuvwxyz"), "C3FCD3D76192E4007DFB496CCA67E13B")
        XCTAssertEqual(MD5.hash(data: Data("abc".utf8)), MD5.hash("abc"))
        XCTAssertNotEqual(MD5.hash("abc"), MD5.hash("abd"))
    }
}

final class DateTextTests: XCTestCase {

    func testDateTextFormatsAndParsesWithExplicitTimeZone() {
        let tz = TimeZone(secondsFromGMT: 8 * 3600)!
        let date = DateText.shared.date("2026-09-22 07:19:28", formats: ["yyyy-MM-dd HH:mm:ss"], locale: "zh_CN", timeZone: tz)!
        XCTAssertEqual(DateText.shared.string(date, "yyyy-MM-dd HH:mm:ss", timeZone: tz), "2026-09-22 07:19:28")
        XCTAssertNil(DateText.shared.date("not-a-date", formats: ["yyyy-MM-dd HH:mm:ss"]))
    }
}

final class DTCDictionaryTests: XCTestCase {

    func testDTCDictionaryLookupIsCaseInsensitiveAndTranslateFallsBack() {
        XCTAssertEqual(DTCDictionary.lookup("p0300")?.description, "随机/多缸检测不到点火")
        XCTAssertEqual(DTCDictionary.lookup("P0446")?.severity, "info")
        XCTAssertNil(DTCDictionary.lookup("ZZZZ"))
        XCTAssertEqual(DTCDictionary.translate("p0300"), "随机/多缸检测不到点火")
        XCTAssertEqual(DTCDictionary.translate("ZZZZ"), "未知故障码（ZZZZ）")
    }
}

final class AppInfoAndConstantsTests: XCTestCase {

    func testAppInfoVersionLineAlwaysHasSeparator() {
        let line = AppInfo.versionLine
        XCTAssertTrue(line.contains(" ("))
        XCTAssertTrue(line.contains(")"))
        XCTAssertEqual(AppInfo.versionLine, "\(AppInfo.version) (\(AppInfo.build))")
    }

    func testMaintenanceConstantsKeysAndIntervalAreStable() {
        XCTAssertEqual(MaintenanceConstants.lastServiceMileageKey, "carkeeper_last_service_mileage")
        XCTAssertEqual(MaintenanceConstants.defaultServiceInterval, 10000)
    }
}
