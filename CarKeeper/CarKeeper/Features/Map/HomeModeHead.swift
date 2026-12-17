import SwiftUI

struct HomeModeHead: View {
    let mode: HomeMode

    @Environment(AppStore.self) private var store

    // Round 37: naming these two sizes so the 54/44 split reads as a
    // deliberate two-tier scale (real value vs. data-missing fallback)
    // rather than two numbers that happen to differ. Scoped to this file
    // only - MapSpineReadouts' own 32pt/19pt DSBigNumber call sites serve
    // an unrelated card (the map's readout strip) and are not folded in.
    private enum HeroSize {
        static let value: CGFloat = 54
        static let fallback: CGFloat = 44
    }

    private struct Hero {
        let value: String
        var unit: String? = nil
        var caption: String? = nil
        var size: CGFloat = HeroSize.value
        var tint: Color = TokensPalette.primary
    }

    var body: some View {
        if mode == .now {
            EmptyView()
        } else {
            let h = hero
            DSBigNumber(value: h.value, unit: h.unit,
                        caption: h.caption, size: h.size, tint: h.tint)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
        }
    }


    @MainActor
    private var hero: Hero {
        switch mode {
        case .now:
            return Hero(value: "--")
        case .vehicle:
            let s = VM.vehicleSummary(store.vehicle.car, store.control.cache)
            if let km = s?.mileage {
                return Hero(value: "\(km)", unit: "km",
                            caption: Self.line([s?.plate, s?.model]))
            }
            return Hero(value: s?.plate ?? "--", caption: "里程还没上报",
                        size: HeroSize.fallback, tint: TokensPalette.secondary)
        case .charge:
            let e = VM.energy(store.caches, store.vehicle.car)
            // Round 8 redesign: the home hero for the 充电 tab - arguably
            // the single most-glanced-at number in the whole app - used to
            // render in flat `.primary` label color regardless of charge
            // level, identical to every other hero. Giving it the same
            // red/amber/green semantic the Charge page's own bar already
            // uses means a driver can read "battery is low" from the mode
            // strip itself without opening the page.
            return Hero(value: e.socKnown ? "\(e.socPct)" : "--",
                        unit: e.socKnown ? "%" : nil,
                        caption: Self.line([e.range.isEmpty ? nil : "续航 \(e.range)", e.carName]),
                        tint: e.socKnown ? TokensPalette.socTint(e.socPct) : TokensPalette.secondary)
        case .control:
            let c = VM.comfortStatus(store.caches)
            return Hero(value: c.cabinTemp, unit: "°C",
                        caption: Self.line(["空调 \(c.acText)"]))
        case .trips:
            let today = store.trip.tripHistory.filter { Calendar.current.isDateInToday($0.startTime) }
            let km = today.reduce(0.0) { $0 + $1.distanceKm }
            return Hero(value: String(format: "%.1f", km), unit: "km",
                        caption: today.isEmpty ? "今天还没有行程" : "今天 · \(today.count) 段")
        case .mine:
            let plate = VM.vehicleSummary(store.vehicle.car, store.control.cache)?.plate
            if let u = VM.userModel(store.user) {
                let name = u.nickname.isEmpty ? u.name : u.nickname
                return Hero(value: name.isEmpty ? "--" : name,
                            caption: Self.line([plate, u.mobile]), size: HeroSize.fallback)
            }
            return Hero(value: "--", caption: "还没取到账号信息", size: HeroSize.fallback, tint: TokensPalette.secondary)
        }
    }

    // Round 23: this private copy of the SOC red/amber/green rule was a
    // byte-for-byte duplicate of `ChargeView`'s own private `socTint` -
    // both now use the single shared `TokensPalette.socTint` (see that
    // round's Tokens.swift note), which also makes this page's hero
    // number consistent with `EnergyModel.socCls` (migrated in the same
    // round), not just with ChargeView.

    private static func line(_ parts: [String?]) -> String {
        parts.compactMap { $0 }
            .filter { !$0.isEmpty && $0 != "--" }
            .joined(separator: " · ")
    }
}
