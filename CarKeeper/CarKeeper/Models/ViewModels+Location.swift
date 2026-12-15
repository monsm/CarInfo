import Foundation

// MARK: - VM: location / heading domain
// Split out of ViewModels.swift (round 2) - see that file's header note.

extension VM {

    /// Resolves the car's location the same way everywhere it is needed
    /// (`locStatus`, `headingDegFast`): prefer the dedicated location cache,
    /// but fall back to the location nested inside the pm25 cache's
    /// `carLocationResp` when the dedicated one is missing or looks empty
    /// (no address and no coordinate). This exact fallback used to be
    /// duplicated verbatim in both functions; it is now one place. Kept
    /// `private` and in the same file as its only two callers below, since
    /// `private` in Swift is file-scoped (an `extension VM` in a different
    /// file could not see it).
    private static func resolvedLocation(_ cache: [String: Any?]) -> CACarLocation? {
        let locRaw = CACarLocation(FlexObject(ciVal(cache, "location")))
        guard let locRaw else {
            return CACarPm25(FlexObject(ciVal(cache, "pm25")))?.carLocationResp
        }
        let hasAddr = !(locRaw.addrDesc ?? "").isEmpty
        let hasCoord = locRaw.lat != nil && locRaw.lng != nil
        if hasAddr || hasCoord { return locRaw }
        return CACarPm25(FlexObject(ciVal(cache, "pm25")))?.carLocationResp ?? locRaw
    }

    static func locStatus(_ cache: [String: Any?]) -> LocModel {
        let control = ciVal(cache, "control")
        let typedControl = CAControlStatus(FlexObject(control))
        let hasCtrl = control != nil
        let loc = resolvedLocation(cache)
        let gpsOk = loc?.validGps
        let heading = loc?.heading
        let deg = heading == nil ? 0 : VM.norm360(heading!)
        let sat = typedControl?.satNum
        let satAlt: String = (hasCtrl && sat != nil)
            ? "\(sat!) 颗 · 海拔 \(n1(typedControl?.alti) ?? "--") m"
            : "--"
        return LocModel(
            addr: loc?.addrDesc ?? "",
            snap: loc?.locationImgUrl ?? loc?.thumbnailLocationImgUrl ?? "",
            gpsText: gpsOk == nil ? "--" : (gpsOk! ? "GPS 信号有效" : "GPS 信号异常"),
            gpsCls: gpsOk == nil ? "na" : (gpsOk! ? "ok" : "bad"),
            dir: heading == nil ? "--" : VM.directionText(deg),
            deg: heading == nil ? "--" : "\(Int(deg.rounded()))°",
            degNum: heading == nil ? 0 : Int(deg.rounded()),
            satAlt: satAlt,
            lat: loc?.lat.map { "\($0)" } ?? "--",
            lng: loc?.lng.map { "\($0)" } ?? "--"
        )
    }

    static func isMovingFast(_ cache: [String: Any?]) -> Bool {
        guard let location = CACarLocation(FlexObject(ciVal(cache, "location"))) else { return false }
        return (location.speed ?? 0) > 0
    }

    static func headingDegFast(_ cache: [String: Any?]) -> Double {
        guard let heading = resolvedLocation(cache)?.heading else { return 0 }
        return VM.norm360(heading)
    }
}
