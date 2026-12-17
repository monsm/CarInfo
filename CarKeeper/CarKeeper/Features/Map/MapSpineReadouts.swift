import SwiftUI
import MapKit
import CoreLocation


extension MapSpineView {

    struct Readout: Identifiable {
        let id: String
        let key: String
        let value: String
        var unit: String? = nil
        var cls: String = "na"
    }

    func readoutRow(_ items: [Readout]) -> some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(items) { c in
                readoutCell(c)
            }
        }
    }

    @MainActor
    func readoutsPrimary(_ d: MapSpineData) -> [Readout] {
        let speed = VM.driveStatus(store.caches).speed
        return [
            Readout(id: "range", key: "续航",
                    value: d.rangeText == "--" ? "无数据" : d.rangeText,
                    unit: d.rangeText == "--" ? nil : "km"),
            Readout(id: "soc", key: "电量",
                    value: d.socKnown ? "\(d.socPct)" : "--",
                    unit: d.socKnown ? "%" : nil, cls: d.socCls),
            Readout(id: "speed", key: "车速",
                    value: speed == "--" ? "无数据" : speed,
                    unit: speed == "--" ? nil : "km/h")
        ]
    }

    @MainActor
    func readoutsMore(_ d: MapSpineData) -> [Readout] {
        let lock = VM.bodyStatus(store.caches).first { $0.label == "车锁" }
        let lowest = d.tyres.min { (Int($0.kpa) ?? Int.max) < (Int($1.kpa) ?? Int.max) }
        var out: [Readout] = [
            Readout(id: "tyre", key: "胎压",
                    value: lowest?.kpa ?? "无数据",
                    unit: lowest == nil ? nil : "kPa",
                    cls: lowest?.warn == true ? "bad" : "na"),
            Readout(id: "lock", key: "车锁",
                    value: lock?.text ?? "无数据",
                    cls: lock?.cls ?? "na")
        ]
        if let ttf = d.timeToFull, !ttf.isEmpty {
            out.append(Readout(id: "ttf", key: "充满", value: ttf))
        }
        return out
    }

    @MainActor
    func readoutsRest(_ d: MapSpineData) -> [Readout] {
        var out: [Readout] = []
        if !d.headingText.isEmpty, d.headingText != "--" {
            out.append(Readout(id: "heading", key: "航向", value: d.headingText))
        }
        if !d.gpsText.isEmpty, d.gpsText != "--" {
            out.append(Readout(id: "gps", key: "GPS", value: d.gpsText, cls: d.gpsCls))
        }
        return out
    }

    func readoutCell(_ r: Readout) -> some View {
        VStack(spacing: TokensSpacing.xxs) {
            HStack(alignment: .firstTextBaseline, spacing: TokensSpacing.xxs) {
                Text(r.value)
                    .font(TokensTypo.digits(16))
                    .foregroundStyle(r.cls == "na" ? TokensPalette.primary
                                                   : TokensPalette.statusColor(r.cls))
                    // Round 24 audit: this cell sits in a row of 2-3 equal-width
                    // columns (`readoutRow`/`readoutsMore`/`readoutsRest`) - the
                    // column itself flexes with `.frame(maxWidth: .infinity)`, so
                    // it isn't a fixed-size container. `digits(16)` is already
                    // capped at 1.3x via `scaledSize`, but it had no line-limit of
                    // its own, so a long value (e.g. a multi-digit kPa/°C reading)
                    // at the top
                    // accessibility size could wrap and break the tidy
                    // value-over-label column shape. Shrink before wrapping.
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                if let unit = r.unit {
                    Text(unit)
                        .font(TokensTypo.caption2)
                        .foregroundStyle(TokensPalette.tertiary)
                }
            }
            Text(r.key)
                .font(TokensTypo.caption2)
                .foregroundStyle(TokensPalette.tertiary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .center)
        .multilineTextAlignment(.center)
        .accessibilityElement(children: .combine)
        // Round 7 arbitration: colour is the only channel that currently
        // carries the "胎压过低 / 车锁未锁" warning for these readouts -
        // VoiceOver users heard a bare number with no sense anything was
        // wrong. Append the same ok/bad wording DSKeyValueRow/DSChip
        // already bake into their own accessibility text elsewhere.
        .accessibilityLabel(Text(
            (r.unit.map { "\(r.key) \(r.value) \($0)" } ?? "\(r.key) \(r.value)")
            + (r.cls == "bad" ? "，异常" : "")))
    }


    @MainActor
    func drawerHead(_ d: MapSpineData, handle: DrawerHandle) -> some View {
        VStack(alignment: .leading, spacing: TokensSpacing.md) {
            drawerGrabber(handle)
            summaryBar(d)
        }
    }

    // Round 9 redesign: this used to be three equal-width DSBigNumber
    // columns (range / SOC / speed) in a plain grid - no visual hierarchy,
    // just three numbers of identical size fighting for attention. Broke
    // that symmetry: SOC becomes a dashboard-style gauge dial on the
    // left (the one reading most people actually glance at first), a
    // hairline divider separates it from a stacked range/speed pair on
    // the right where range is large and speed is clearly secondary.
    @MainActor
    func summaryBar(_ d: MapSpineData) -> some View {
        let items = readoutsPrimary(d)
        let range = items[0]
        let soc = items[1]
        let speedItem = items[2]
        let socTint = soc.cls == "na" ? TokensPalette.primary : TokensPalette.statusColor(soc.cls)
        return HStack(alignment: .center, spacing: TokensSpacing.lg) {
            DSRing(progress: d.socKnown ? Double(d.socPct) / 100.0 : 0, tint: socTint,
                   size: 92, lineWidth: 10, gapDegrees: 112, showsTicks: true, tickCount: 20) {
                VStack(spacing: 0) {
                    HStack(alignment: .firstTextBaseline, spacing: 1) {
                        Text(soc.value)
                            .font(TokensTypo.display(28, weight: .bold))
                            .foregroundStyle(socTint)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                        if let unit = soc.unit {
                            Text(unit)
                                .font(TokensTypo.caption2)
                                .foregroundStyle(TokensPalette.secondary)
                        }
                    }
                    Text(soc.key)
                        .font(TokensTypo.caption2)
                        .foregroundStyle(TokensPalette.tertiary)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(Text(soc.key))
            .accessibilityValue(Text(soc.unit.map { "\(soc.value)\($0)" } ?? soc.value))

            Rectangle()
                .fill(TokensPalette.hairline)
                .frame(width: TokensHair.line, height: 58)

            VStack(alignment: .leading, spacing: TokensSpacing.sm) {
                DSBigNumber(value: range.value, unit: range.unit, caption: range.key,
                            size: 32,
                            tint: range.cls == "na" ? TokensPalette.primary
                                                     : TokensPalette.statusColor(range.cls),
                            alignment: .leading, weight: .bold)
                DSBigNumber(value: speedItem.value, unit: speedItem.unit, caption: speedItem.key,
                            size: 19,
                            tint: TokensPalette.secondary,
                            alignment: .leading, weight: .semibold)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .contain)
    }

    @MainActor
    func drawerGrabber(_ handle: DrawerHandle) -> some View {
        Capsule()
            .fill(TokensPalette.track)
            .frame(width: 36, height: 5)
            .frame(maxWidth: .infinity)
            // Round 5 arbitration：原来热区只有 TokensSpacing.lg（24pt），低于 44pt
            // 的最小点按标准，而这是地图主屏常驻的展开/收起把手。视觉胶囊仍保持
            // 5pt 高，只放大点击/拖拽判定区域。
            .frame(minHeight: TokensSize.tap)
            .contentShape(Rectangle())
            .onTapGesture {
                TokensHaptic.select()
                handle.toggle()
            }
            .highPriorityGesture(drawerDrag(handle))
            .accessibilityElement()
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(Text("更多读数"))
            .accessibilityValue(Text(handle.open ? "已展开" : "已收起"))
            .accessibilityAction { handle.toggle() }
    }

    func drawerDrag(_ handle: DrawerHandle) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .global)
            .onChanged { v in
                let travel = max(80, handle.height)
                let base: CGFloat = handle.open ? 1 : 0
                let next = min(1, max(0, base - v.translation.height / travel))
                if next != handle.reveal.wrappedValue { handle.reveal.wrappedValue = next }
            }
            .onEnded { v in
                let dy = v.predictedEndTranslation.height
                let wantsOpen = handle.reveal.wrappedValue > 0.5 ? (dy <= 60) : (dy < -60)
                handle.land(wantsOpen)
            }
    }

    @MainActor
    func readoutsDrawer(_ d: MapSpineData) -> some View {
        let rest = readoutsRest(d)
        return VStack(alignment: .leading, spacing: TokensSpacing.md) {
            readoutRow(readoutsMore(d))
            if !rest.isEmpty {
                DSDivider()
                readoutRow(rest)
            }
        }
    }

}

