
import SwiftUI
import MapKit

private let tripCardStep: Int = 5

private let tripCardCap: Int = 30

struct TripsEventsView: View {
    @Environment(AppStore.self) private var store
    @ObservedObject private var routes = RouteService.shared
    @EnvironmentObject private var nav: NavState
    @State private var tab: HomeSub = .journeys

    @State private var shownTrips = tripCardStep

    @State private var eventDays = 3

    @State private var flippedTrip: Double? = nil

    // Round 5 arbitration：全项目没有任何地方响应"减弱动态效果"系统设置，这里
    // 的 180 度 3D 翻转卡片是审计证据里明确点名的一处。开启减弱动态后改用简单
    // 的淡入淡出代替 3D 翻转，不再有旋转位移。
    @Environment(\.accessibilityReduceMotion) private var reduceMotion



    private var trips: [AppStore.TripRecord] {
        store.trip.tripHistory.sorted { $0.startTime > $1.startTime }
    }

    private var hotspots: [MapHotspot] {
        MapSpineData.clusterHotspots(from: store.location.parkingHistory, excluding: store.location.parkingLocation)
    }

    // Round 11 follow-up (data-mining UI hookup): same parkingHistory
    // clustering as hotspots above, plus the time-of-day/weekday pattern
    // AN.placeHabits adds on top - see PlaceHabitsCard.swift's header.
    private var placeHabits: [PlaceHabit] {
        AN.placeHabits(from: store.location.parkingHistory, excluding: store.location.parkingLocation)
    }

    private var tripsFromMessages: [AppStore.TripRecord] {
        let raw = store.caches["messages"] as? [[String: Any]] ?? []
        return TripBuilder.displayTrips(from: TripBuilder.events(from: raw))
    }

    private var displayTrips: [AppStore.TripRecord] {
        TripBuilder.merge(fromMessages: tripsFromMessages, stored: trips)
    }

    private func loadMoreTrips() {
        guard shownTrips < tripCardCap else { return }
        shownTrips = min(shownTrips + tripCardStep, tripCardCap)
    }

    // Round 36: both of these used to be plain text blocks with no visual
    // tie back to the dot-and-line timeline motif every trip card above
    // them uses (`timelineRow`'s leading `Circle` + connecting hairline).
    // They are genuinely different situations - one is "more is loading
    // in this same list" (transient, one line is enough), the other is a
    // hard structural cap that needs its "why" explained (two lines) - so
    // their content stays different lengths, but both now sit under the
    // same hollow "end of chain" dot in the same leading column width as
    // every trip card, instead of one having an arrow icon and the other
    // none. That hollow dot (vs. the solid accent dot used while the
    // timeline is still running) is the actual unifying terminus signal.
    private var timelineTerminusDot: some View {
        Circle()
            .strokeBorder(TokensPalette.tertiary, lineWidth: 1.5)
            .frame(width: 9, height: 9)
            .frame(width: 9)
    }

    private func moreTripsNote(_ rest: Int) -> some View {
        HStack(alignment: .top, spacing: TokensSpacing.md) {
            timelineTerminusDot
            Text("往下滑，剩下的 \(rest) 段接着出来")
                .font(TokensTypo.footnote)
                .foregroundStyle(TokensPalette.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func restAsMessagesRow(_ rest: Int) -> some View {
        HStack(alignment: .top, spacing: TokensSpacing.md) {
            timelineTerminusDot
            VStack(alignment: .leading, spacing: TokensSpacing.xs) {
                Text("再往前的 \(rest) 段在「事件」那一段里，按时间列着。")
                    .font(TokensTypo.footnote)
                    .foregroundStyle(TokensPalette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("每一段在这里都会占一张地图，所以封顶 30 段。")
                    .font(TokensTypo.caption)
                    .foregroundStyle(TokensPalette.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @MainActor
    private var cards: [StackCard] {
        var out = HomeMode.trips.headCards
        out.append(StackCard(id: "tabs", content: AnyView(
            DSSegmentPicker(options: HomeSub.tripsTabs.map { (value: $0, title: $0.title) },
                            selection: $tab,
                            label: "出行页面分类"))))
        switch tab {
        case .events:
            out.append(StackCard(id: "events", title: "车的事件",
                                 content: AnyView(MessagesSection(shownDays: $eventDays))))
        case .score:
            out.append(StackCard(id: "score", title: "驾驶评分", content: AnyView(ScoreSection())))
        default:
            out.append(contentsOf: journeyCards)
        }
        return out
    }

    @MainActor
    private var journeyCards: [StackCard] {
        var out: [StackCard] = []
        let list = displayTrips
        let visible = Array(list.prefix(min(shownTrips, tripCardCap)))
        if list.isEmpty {
            out.append(StackCard(id: "empty", content: AnyView(emptyState)))
        } else {
            out.append(StackCard(id: "summary", title: "概览",
                                 at: store.cacheTime("messages"),
                                 content: AnyView(summaryHeader(list))))
            for (idx, trip) in visible.enumerated() {
                let isLast = idx == visible.count - 1 && visible.count == list.count
                out.append(StackCard(id: "trip-\(idx)", title: "行程",
                                     value: String(format: "%.1f km", trip.distanceKm), cls: "ok",
                                     content: AnyView(timelineRow(trip, isLast: isLast))))
            }
            if visible.count < min(list.count, tripCardCap) {
                let rest = min(list.count, tripCardCap) - visible.count
                out.append(StackCard(id: "more-trips", title: "还有 \(rest) 段",
                                     content: AnyView(moreTripsNote(rest))))
            } else if list.count > tripCardCap {
                out.append(StackCard(id: "rest-as-messages", title: "更早的 \(list.count - tripCardCap) 段",
                                     content: AnyView(restAsMessagesRow(list.count - tripCardCap))))
            }
            if !hotspots.isEmpty {
                out.append(StackCard(id: "hotspots", title: "常停之地",
                                     content: AnyView(hotspotsBand(hotspots))))
            }
            // Round 14: this card used to vanish entirely whenever
            // `placeHabits` was empty - a driver who hasn't yet revisited
            // any single spot (within AN.clusterGroupIndices' ~80m/≥2-
            // visit rule) never saw the feature exist at all, with no hint
            // that it was accumulating rather than missing. Now the card
            // always renders; PlaceHabitsCard itself picks an honest
            // empty state when `habits` is empty, distinguishing "never
            // parked" from "parked, nothing repeated yet" via
            // `hasParkingHistory`.
            out.append(StackCard(id: "habits", title: "常去地点",
                                 content: AnyView(PlaceHabitsCard(
                                     habits: placeHabits,
                                     hasParkingHistory: !store.location.parkingHistory.isEmpty))))
        }
        return out
    }

    private func consumeHint() {
        guard let hint = nav.homeSub, HomeSub.tripsTabs.contains(hint) else { return }
        tab = hint
        nav.homeSub = nil
    }

    private var reachBottom: (() -> Void)? {
        switch tab {
        case .journeys: return { loadMoreTrips() }
        case .events: return { loadMoreEventDays() }
        default: return nil
        }
    }

    private func loadMoreEventDays() {
        eventDays += 3
    }

    var body: some View {
        StackPageView(accent: HomeMode.trips.accent, label: "出行", cards: cards,
                      onReachBottom: reachBottom)
        .dsPageTitle("出行")
        .accessibilityLabel(Text("出行"))
        .onAppear { consumeHint() }
        .onChange(of: nav.homeSub) { _, _ in consumeHint() }
    }

    private var emptyState: some View {
        VStack(spacing: TokensSpacing.md) {
            Image(safeSymbol: "point.topleft.down.to.point.bottomright.curvepath",
                            fallback: "point.topleft.down.to.point.bottomright.curvepath")
                .font(TokensTypo.fixed(34, weight: .light))
                .foregroundStyle(TokensPalette.tertiary)
                .accessibilityHidden(true)
            Text("还没有行程记录")
                .font(TokensTypo.headline)
                .foregroundStyle(TokensPalette.primary)
            Text("点火与熄火各记一次，配成一段行程。")
                .font(TokensTypo.footnote)
                .foregroundStyle(TokensPalette.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, TokensSpacing.xxl)
    }

    private func summaryHeader(_ trips: [AppStore.TripRecord]) -> some View {
        let totalKm = trips.reduce(0) { $0 + $1.distanceKm }
        let kms = trips.compactMap(\.kmPerPercent)
        let avgKm = kms.isEmpty ? nil : kms.reduce(0, +) / Double(kms.count)
        return VStack(alignment: .leading, spacing: TokensSpacing.xs) {
            Text("全部 \(trips.count) 段行程")
                .font(TokensTypo.footnote)
                .foregroundStyle(TokensPalette.secondary)
            HStack(alignment: .firstTextBaseline, spacing: TokensSpacing.sm) {
                Text(String(format: "%.0f", totalKm))
                    .font(TokensTypo.digits(56))
                    .foregroundStyle(TokensPalette.primary)
                Text("km 合计")
                    .font(TokensTypo.footnote)
                    .foregroundStyle(TokensPalette.tertiary)
                Spacer(minLength: 0)
                if let avgKm {
                    Text(String(format: "均 %.1f km/1%", avgKm))
                        .font(TokensTypo.digits(15))
                        .foregroundStyle(TokensPalette.secondary)
                }
            }
        }
        .padding(.bottom, TokensSpacing.lg)
    }

    private func timelineRow(_ trip: AppStore.TripRecord, isLast: Bool) -> some View {
        HStack(alignment: .top, spacing: TokensSpacing.md) {
            VStack(spacing: 0) {
                Circle()
                    .fill(TokensPalette.accent)
                    .frame(width: 9, height: 9)
                if !isLast {
                    Rectangle()
                        .fill(TokensPalette.hairline)
                        .frame(width: 1.5)
                        .frame(maxHeight: .infinity)
                }
            }
            .frame(width: 9)

            tripFlip(trip)
        }
        .padding(.bottom, TokensSpacing.xl)
    }

    @ViewBuilder
    private func tripFlip(_ trip: AppStore.TripRecord) -> some View {
        let key = trip.startTime.timeIntervalSince1970
        let flipped = flippedTrip == key
        tripBack(trip)
            .opacity(flipped ? 1 : 0)
            .rotation3DEffect(.degrees(reduceMotion ? 0 : (flipped ? 0 : -180)), axis: (x: 0, y: 1, z: 0))
            .accessibilityHidden(!flipped)
            .overlay {
                tripFront(trip)
                    .opacity(flipped ? 0 : 1)
                    .rotation3DEffect(.degrees(reduceMotion ? 0 : (flipped ? 180 : 0)), axis: (x: 0, y: 1, z: 0))
                    .accessibilityHidden(flipped)
            }
        .contentShape(Rectangle())
        .onTapGesture {
            TokensHaptic.tap()
            withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : TokensMotion.value) {
                flippedTrip = flipped ? nil : key
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityHint(Text(flipped ? "点一下翻回正面" : "点一下翻到背面看详情"))
        .accessibilityAction { flippedTrip = flipped ? nil : key }
    }

    private func tripFront(_ trip: AppStore.TripRecord) -> some View {
        VStack(alignment: .leading, spacing: TokensSpacing.sm) {
            headerText(trip)
            MiniTripMap(from: trip.startLocation?.coordinate, to: trip.endLocation?.coordinate)
                .frame(maxWidth: .infinity)
                .frame(minHeight: 132, maxHeight: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: TokensRadius.medium, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: TokensRadius.medium, style: .continuous)
                        .strokeBorder(TokensPalette.hairline, lineWidth: 0.5)
                )
            placeNamesRow(trip)
            statsRow(trip)
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    @ViewBuilder
    private func placeNamesRow(_ trip: AppStore.TripRecord) -> some View {
        if !trip.startAddr.isEmpty || !trip.endAddr.isEmpty {
            HStack(alignment: .firstTextBaseline, spacing: TokensSpacing.xs) {
                Text(trip.startAddr.isEmpty ? "起点未知" : trip.startAddr)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Image(safeSymbol: "arrow.right", fallback: "arrow.right")
                    .font(TokensTypo.caption2)
                    .foregroundStyle(TokensPalette.tertiary)
                    .accessibilityLabel(Text("到"))
                Text(trip.endAddr.isEmpty ? "终点未知" : trip.endAddr)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .font(TokensTypo.caption)
            .foregroundStyle(TokensPalette.secondary)
        }
    }

    private func tripBack(_ trip: AppStore.TripRecord) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            headerText(trip)
            ForEach(tripBackRows(trip)) { row in
                DSDivider()
                DSKeyValueRow(key: row.key, value: row.value)
            }
        }
    }

    private struct TripBackRow: Identifiable {
        let id: String
        let key: String
        let value: String
    }

    private func tripBackRows(_ trip: AppStore.TripRecord) -> [TripBackRow] {
        var rows: [TripBackRow] = [
            TripBackRow(id: "depart", key: "出发",
                        value: trip.startTime.formatted(date: .omitted, time: .shortened)),
            TripBackRow(id: "arrive", key: "到达",
                        value: trip.endTime.map { $0.formatted(date: .omitted, time: .shortened) }
                               ?? "还没熄火"),
            TripBackRow(id: "duration", key: "时长", value: trip.durationText),
            TripBackRow(id: "straight", key: "两点直线",
                        value: String(format: "%.1f km", trip.distanceKm)),
        ]
        if let road = roadRoute(trip) {
            rows.append(TripBackRow(id: "road", key: "路线长度",
                                    value: String(format: "%.1f km", road.distanceMeters / 1000)))
        }
        if !trip.startAddr.isEmpty {
            rows.append(TripBackRow(id: "start", key: "起点", value: trip.startAddr))
        }
        if !trip.endAddr.isEmpty {
            rows.append(TripBackRow(id: "end", key: "终点", value: trip.endAddr))
        }
        if let kmPerPct = trip.kmPerPercent {
            rows.append(TripBackRow(id: "perPercent", key: "每 1% 电量",
                                    value: String(format: "%.2f km", kmPerPct)))
        }
        return rows
    }

    private func headerText(_ trip: AppStore.TripRecord) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(dayText(trip.startTime))
                .font(TokensTypo.subheadline)
                .foregroundStyle(TokensPalette.primary)
            Spacer(minLength: 0)
            Text(trip.durationText)
                .font(TokensTypo.caption)
                .foregroundStyle(TokensPalette.tertiary)
        }
    }

    private func dayText(_ date: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) { return "今天 " + date.formatted(date: .omitted, time: .shortened) }
        if cal.isDateInYesterday(date) { return "昨天 " + date.formatted(date: .omitted, time: .shortened) }
        return date.formatted(date: .abbreviated, time: .shortened)
    }

    private func statsRow(_ trip: AppStore.TripRecord) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: TokensSpacing.md) {
            Text(String(format: "%.1f km", trip.distanceKm))
                .font(TokensTypo.digits(17))
                .foregroundStyle(TokensPalette.primary)
            Text(trip.distanceLabel)
                .font(TokensTypo.caption2)
                .foregroundStyle(TokensPalette.tertiary)
            Spacer(minLength: 0)
            if let kmPerPct = trip.kmPerPercent {
                Text(String(format: "%.1f km / 1%% 电量", kmPerPct))
                    .font(TokensTypo.caption)
                    .foregroundStyle(TokensPalette.tertiary)
            }
            Image(safeSymbol: "arrow.triangle.2.circlepath", fallback: "arrow.triangle.2.circlepath")
                .font(TokensTypo.caption2)
                .foregroundStyle(TokensPalette.tertiary)
                .accessibilityHidden(true)
        }
    }

    private func roadRoute(_ trip: AppStore.TripRecord) -> RouteService.Route? {
        guard let a = trip.startLocation?.coordinate, let b = trip.endLocation?.coordinate else {
            return nil
        }
        return routes.cached(from: a, to: b)
    }

    // Round 7 arbitration: the map drawer's "全部停车与旅程" button sends
    // users here expecting the complete parking-spot list it named, but
    // this band used to cap at the same `.prefix(3)` as the map's own
    // preview - so the "全部" promise led to an identical truncated view,
    // not a real list. Raised the cap to a generous bound instead of a
    // meaningless-but-unbounded render; clusterHotspots already groups by
    // ≥80m so this realistically covers everywhere the car has parked.
    private func hotspotsBand(_ spots: [MapHotspot]) -> some View {
        VStack(alignment: .leading, spacing: TokensSpacing.sm) {
            ForEach(spots.prefix(20)) { s in
                HStack(alignment: .firstTextBaseline) {
                    Image(safeSymbol: "mappin.circle.fill", fallback: "mappin.circle.fill")
                        .font(TokensTypo.fixed(13))
                        .foregroundStyle(TokensPalette.accent)
                        .accessibilityHidden(true)
                    Text("\(s.visits) 次")
                        .font(TokensTypo.footnote)
                        .foregroundStyle(TokensPalette.primary)
                    Spacer(minLength: 0)
                    Text(MapSpineData.agoText(s.lastVisit))
                        .font(TokensTypo.caption)
                        .foregroundStyle(TokensPalette.tertiary)
                }
            }
            Text("停车史聚类（±80 米算同一处）")
                .font(TokensTypo.caption)
                .foregroundStyle(TokensPalette.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, TokensSpacing.lg)
    }
}


struct MiniTripMap: View {
    let from: CLLocationCoordinate2D?
    let to: CLLocationCoordinate2D?

    @State private var road: [CLLocationCoordinate2D] = []
    @State private var tried = false

    @State private var camera: MapCameraPosition = .automatic

    var body: some View {
        if let a = from, let b = to {
            Map(position: $camera) {
                let pts = line(a, b)
                MapPolyline(MKPolyline(coordinates: pts, count: pts.count))
                    .stroke(TokensPalette.accent.opacity(0.9),
                            style: StrokeStyle(lineWidth: 3, lineCap: .round))
                Annotation("", coordinate: a) { endpoint("起", TokensPalette.success) }
                Annotation("", coordinate: b) { endpoint("终", TokensPalette.accent) }
            }
            .mapStyle(.standard(elevation: .flat, emphasis: .muted,
                                pointsOfInterest: .excludingAll, showsTraffic: false))
            .allowsHitTesting(false)
            .task(id: routeKey(a, b)) {
                road = []
                tried = false
                camera = fit(a, b)
                let points = await RouteService.shared.route(from: a, to: b)?.points ?? []
                guard !Task.isCancelled else {
                    return
                }
                road = points
                tried = true
                camera = fit(a, b)
            }
            .overlay(alignment: .bottomLeading) { fallbackNote }
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: TokensRadius.medium, style: .continuous)
                    .fill(TokensPalette.panel)
                Text("这一段没有记录坐标")
                    .font(TokensTypo.caption)
                    .foregroundStyle(TokensPalette.tertiary)
            }
        }
    }

    private func line(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> [CLLocationCoordinate2D] {
        road.count > 1 ? road : [a, b]
    }

    private func fit(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> MapCameraPosition {
        let pts = line(a, b)
        let lats = pts.map(\.latitude)
        let lngs = pts.map(\.longitude)
        let minLat = lats.min() ?? a.latitude, maxLat = lats.max() ?? a.latitude
        let minLng = lngs.min() ?? a.longitude, maxLng = lngs.max() ?? a.longitude
        let midLat = (minLat + maxLat) / 2
        let midLng = (minLng + maxLng) / 2
        let spanLat = (maxLat - minLat) * 111_000
        let spanLng = (maxLng - minLng) * 111_000 * max(0.2, cos(midLat * .pi / 180))
        return .camera(MapCamera(
            centerCoordinate: CLLocationCoordinate2D(latitude: midLat, longitude: midLng),
            distance: max(max(spanLat, spanLng) * 2.4, 900),
            heading: 0,
            pitch: 0))
    }

    @ViewBuilder
    private var fallbackNote: some View {
        if tried && road.isEmpty {
            Text("线是两点连线")
                .font(TokensTypo.caption2)
                .foregroundStyle(TokensPalette.secondary)
                .padding(.horizontal, TokensSpacing.xs)
                .padding(.vertical, TokensSpacing.xxs)
                .background(TokensPalette.panel, in: Capsule())
                .padding(TokensSpacing.xs)
        }
    }

    private func endpoint(_ text: String, _ color: Color) -> some View {
        Text(text)
            .font(TokensTypo.fixed(11, weight: .bold))
            .foregroundStyle(TokensPalette.labelOnTint)
            .frame(width: 20, height: 20)
            .background(Circle().fill(color))
            .overlay(Circle().strokeBorder(TokensPalette.surface, lineWidth: 2))
    }

    private func routeKey(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> String {
        String(format: "%.5f,%.5f>%.5f,%.5f", a.latitude, a.longitude, b.latitude, b.longitude)
    }
}
