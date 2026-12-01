import SwiftUI

// MARK: - Round 8 redesign (information-completeness fix)
//
// `VM.comfortStatus` (ViewModels+Control.swift) has computed a full
// `ComfortModel` since round 2 - AC on/off + set temperature + fan speed,
// driver/passenger seat heat+ventilation, in-cabin and outdoor PM2.5, cabin
// vs outdoor temperature, air-purifier state - sourced from real
// `getControlStatus`/`getCarPm25ByCarId` fields. But across the entire
// Features tree only two of its ten properties were ever read
// (`cabinTemp` + `acText`, both inside the one-line Map home hero caption).
// `seatD`/`seatP`/`pmIn`/`pmOut`/`envTemp`/`purifier` were computed on every
// refresh and shown nowhere - exactly the "modeled but never actually put
// in front of the user" gap this round's audit was asked to find. This is
// the production home for all of it: a dedicated card on the 车控 (Control)
// page, right where a driver is about to issue a climate command and would
// want to see the current state first.
//
// No internal section title here - the hosting `StackCard(title: "舒适", ...)`
// already renders a `GlassCardHead` for this card (see ControlView.cards);
// stacking a second, near-duplicate title inside would repeat the exact
// anti-pattern round 7 had to fix on VehicleTelemetryView.
struct ControlComfortCard: View {
    let comfort: ComfortModel

    var body: some View {
        VStack(alignment: .leading, spacing: TokensSpacing.md) {
            DSStatStrip(items: statItems)
                .overlay(alignment: .top) { DSDivider() }
                .overlay(alignment: .bottom) { DSDivider() }
            VStack(alignment: .leading, spacing: TokensSpacing.sm) {
                detailRow(icon: "snowflake", label: "空调", value: comfort.acText,
                         cls: comfort.acCls)
                detailRow(icon: "car.side.rear.open", label: "主驾座椅", value: comfort.seatD,
                         cls: comfort.seatDCls)
                detailRow(icon: "car.side.front.open", label: "副驾座椅", value: comfort.seatP,
                         cls: comfort.seatPCls)
                if comfort.purifier != "--" {
                    detailRow(icon: "aqi.medium", label: "空气净化器", value: comfort.purifier,
                             cls: comfort.purifier == "运行" ? "ok" : "na")
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    private var statItems: [DSStatStrip.Item] {
        var items: [DSStatStrip.Item] = [
            .init("车内温度", comfort.cabinTemp, icon: "thermometer.medium"),
            .init("车外温度", comfort.envTemp, icon: "cloud.sun")
        ]
        if comfort.pmIn != "--" || comfort.pmOut != "--" {
            items.append(.init("车内 PM2.5", comfort.pmIn,
                               second: comfort.pmOut == "--" ? nil : "车外 \(comfort.pmOut)",
                               cls: pmCls(comfort.pmIn), icon: "aqi.low"))
        }
        return items
    }

    private func pmCls(_ v: String) -> String {
        guard let n = Double(v) else { return "na" }
        if n >= 75 { return "bad" }
        if n >= 35 { return "warn" }
        return "ok"
    }

    private func detailRow(icon: String, label: String, value: String, cls: String = "na") -> some View {
        HStack(spacing: TokensSpacing.sm) {
            Image(safeSymbol: icon, fallback: "circle")
                .font(TokensTypo.fixed(14))
                .foregroundStyle(TokensPalette.ambient)
                .frame(width: TokensSize.iconColumn, alignment: .center)
            Text(label)
                .font(TokensTypo.subheadline)
                .foregroundStyle(TokensPalette.primary)
            Spacer(minLength: TokensSpacing.sm)
            Text(value)
                .font(TokensTypo.dataSmall)
                .foregroundStyle(cls == "na" ? TokensPalette.secondary : TokensPalette.statusColor(cls))
                .multilineTextAlignment(.trailing)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(minHeight: TokensSpacing.row * 0.7)
        .accessibilityElement(children: .combine)
    }
}
