import SwiftUI
import MapKit
import CoreLocation
import UIKit

struct MapSpineView: View {
    @Environment(AppStore.self) var store
    @EnvironmentObject var nav: NavState
    // Round 7 arbitration: the bottom bar and toast cross-fade were two of
    // the handful of `.animation` call sites never covered by Reduce
    // Motion anywhere in the app, despite being the highest-frequency
    // navigation surface (every mode switch plays this).
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var weather = WeatherService.shared

    @AppStorage(MapSpineLayer.storageKey) private var layerRaw: String = MapSpineLayer.now.rawValue
    @AppStorage(HomeMode.storageKey) private var homeModeRaw: String = HomeMode.now.rawValue
    @State private var modePosition: Double = -1

    @State private var barRowDrag: DSSwipeStrip.RowDrag?

    @State var camera: MapCameraPosition = .automatic
    @State var didCenterOnce = false
    @State var chargers: [MapCharger] = []
    @State private var chargerCenterKey = ""
    @State private var isRefreshing = false
    @State private var showSky = false
    @State private var skyLive = true
    @State private var skyHour: Double = 12

    @AppStorage(MapSpineView.drawerKey) var drawerOpen = false


    @ObservedObject var trace = DriveTrace.shared

    @ObservedObject private var wallpaper = WallpaperService.shared

    @State var follow: MapFollowTarget = .car

    @ObservedObject private var phone = PhoneLocation.shared

    var skyDate: Date {
        SkyLight.date(hour: skyLive ? nil : Int(skyHour.rounded()), from: Date())
    }

    let cameraDistance: Double = 1_400

    let cameraPitch: Double = 0

    @Namespace var mapScope
    @State private var topSafeGap: CGFloat = 0
    var layer: MapSpineLayer { MapSpineLayer(rawValue: layerRaw) ?? .now }
    private var homeMode: HomeMode { HomeMode(rawValue: homeModeRaw) ?? .now }

    // Round 6: `vehicle` is a normal strip member now (see HomeMode.swift's
    // file header), so the special "it isn't really in the strip" branch
    // that used to live here is gone - every mode, `vehicle` included,
    // reads its drag position the same way.
    private var deckPos: Double {
        return modePosition >= 0 ? modePosition : Double(modeIndex)
    }

    private var modeIndex: Int {
        HomeMode.allCases.firstIndex(of: homeMode) ?? 0
    }

    private func fade(_ i: Int) -> Double {
        min(1, abs(Double(i) - deckPos))
    }

    @MainActor private var data: MapSpineData { MapSpineData.build(store: store) }

    static let drawerKey = "carkeeper_map_drawer"

    private static let barTotal: CGFloat = 94
    private static let barGap: CGFloat = 33
    private static let armSize: CGFloat = DSSwipeStrip.barHeight

    private static let barSeam: CGFloat = 9
    private static let barPad: CGFloat = 33
    @State private var quickRequest: ControlRequest?
    @State private var barDragging = false

    private func barRowWidth(_ pageWidth: CGFloat) -> CGFloat {
        max(160, pageWidth - 2 * Self.barPad)
    }
    private func stripLaneWidth(_ pageWidth: CGFloat) -> CGFloat {
        max(120, barRowWidth(pageWidth) - 2 * Self.armSize - 2 * Self.barSeam)
    }

    var body: some View {
        GeometryReader { screen in
            deck(screenWidth: screen.size.width)
        }
        .onChange(of: homeModeRaw) { _, newValue in
            let title = HomeMode(rawValue: newValue)?.title ?? ""
            if !title.isEmpty {
                UIAccessibility.post(notification: .announcement, argument: "\(title) 页")
            }
        }
    }

    private func deck(screenWidth: CGFloat) -> some View {
        ZStack(alignment: .bottom) {
            pageDeck(pageWidth: screenWidth)

            bottomBar(pageWidth: screenWidth)

            if let t = nav.currentToast {
                ToastView(text: t.text, icon: t.icon)
                    .padding(.bottom, Self.barTotal + TokensSpacing.snug)
                    .id(t.text)
            }
        }
        .frame(width: screenWidth)
        .ignoresSafeArea(edges: .bottom)
        .background {
            GeometryReader { g in
                Color.clear
                    .onAppear { topSafeGap = g.frame(in: .global).minY }
                    .onChange(of: g.frame(in: .global).minY) { _, y in topSafeGap = y }
            }
        }
        .environment(\.stackTopInset, topSafeGap + TokensSpacing.md)
        .animation(reduceMotion ? nil : TokensMotion.fade, value: nav.currentToast?.text)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .navigationBar)
        .sheet(isPresented: $showSky) {
            MapSkySheet(data: MapSpineData.build(store: store),
                        skyHour: $skyHour,
                        skyLive: $skyLive,
                        isOpen: $showSky,
                        retryWeather: { await refreshWeatherIfNeeded(force: true) })
        }
        .controlCommandFlow($quickRequest)
        .task {
            if let last = store.location.parkingLocation {
                camera = .camera(MapCamera(centerCoordinate: last.coordinate,
                                           distance: cameraDistance,
                                           heading: 0,
                                           pitch: cameraPitch))
            }
            await refresh()
            centerOnCar(force: true)
            if layer == .charge { await searchChargersIfNeeded() }
            await refreshWeatherIfNeeded()
            await wallpaper.refreshIfStale()
        }
        .onChange(of: layer) { _, new in
            TokensHaptic.select()
            drawerOpen = true
            if new == .charge { Task { await searchChargersIfNeeded() } }
        }
        .onChange(of: store.location.currentLocation?.coordinate.latitude) { _, _ in centerOnCar(force: false)
            if layer == .charge { Task { await searchChargersIfNeeded() } }
        }
        .onChange(of: store.location.mapFocus) { _, f in if let f { focusOn(f) } }
        .onReceive(NotificationCenter.default.publisher(for: .locationUpdated)) { _ in
            centerOnCar(force: false)
        }
        .onChange(of: PhoneLocation.shared.mapCoordinate?.latitude) { _, _ in
            guard follow == .phone, !store.location.isCarMoving else { return }
            fly(to: PhoneLocation.shared.mapCoordinate)
        }
    }

    @MainActor
    private func refreshWeatherIfNeeded(force: Bool = false) async {
        guard let c = data.carCoordinate else { return }
        await WeatherService.shared.refreshIfNeeded(coordinate: c, force: force)
    }


    @ViewBuilder
    private func mapCanvas(_ d: MapSpineData) -> some View {
        Map(position: $camera, scope: mapScope) {
            mapContent(d)
        }
        .mapStyle(.standard(elevation: .flat))
    .mapControls { }
    .mapControlVisibility(.hidden)
        .ignoresSafeArea(edges: .top)
        .accessibilityLabel(Text("地图，车在这张图上"))
    }




    private func bottomBar(pageWidth: CGFloat) -> some View {
        HStack(spacing: Self.barSeam) {
            // Round 6: this used to always open 车辆, the one mode that was
            // deliberately missing from the strip below. Now that 车辆 is a
            // normal strip member (see HomeMode.swift), this arm is
            // repurposed as a "jump back to 现在/地图" shortcut - the
            // conventional always-available recenter button, and no longer
            // the only way to reach an entire feature module.
            // Round 7 arbitration: this shortcut only switches the bottom
            // mode strip back to "现在" - it never recenters the camera or
            // touches location at all, yet shared `location.fill` with the
            // genuinely location-based "手机的位置" button in
            // MapQuickButtons (same screen, visible at the same time).
            // `map.fill` doesn't collide with the location-pin family used
            // for real recenter/locate actions elsewhere in the app.
            arm(icon: "map.fill", current: homeMode == .now) { nav.openMode(.now) }
                .accessibilityLabel(Text(homeMode == .now ? "现在（当前所在）" : "回到现在 / 地图"))
            Spacer(minLength: 0)
            DSSwipeStrip(items: HomeMode.stripItems,
                         selectedID: $homeModeRaw,
                         availableWidth: stripLaneWidth(pageWidth),
                         spillWidth: pageWidth,
                         onDragging: { now in barDragging = now },
                         onPosition: { pos in
                             modePosition = pos
                         },
                         rowDrag: barRowDrag)
            Spacer(minLength: 0)
            quickArm
        }
        .padding(.horizontal, Self.barPad)
        .padding(.bottom, Self.barGap)
        .frame(minWidth: pageWidth, maxWidth: pageWidth)
        .contentShape(Rectangle())
        .animation(reduceMotion ? .easeInOut(duration: 0.2) : TokensMotion.fade, value: barDragging)
        .simultaneousGesture(bottomBarDrag)
    }

    var bottomBarDrag: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { v in
                guard abs(v.translation.width) > abs(v.translation.height) else { return }
                barRowDrag = DSSwipeStrip.RowDrag(
                    translation: v.translation.width,
                    predicted: v.predictedEndTranslation.width,
                    moved: abs(v.translation.width) > 8)
            }
            .onEnded { _ in
                barRowDrag = nil
            }
    }

    @ViewBuilder
    private func arm(icon: String,
                     current: Bool = false,
                     _ run: @escaping () -> Void) -> some View {
        if barDragging {
            armPlaceholder
        } else {
            ZStack {
                Button {
                    TokensHaptic.tap()
                    run()
                } label: {
                    armDisc
                }
                .buttonStyle(.plain)
                armGlyph(icon: icon, current: current)
            }
            .transition(.opacity)
        }
    }

    private var armPlaceholder: some View {
        Color.clear
            .frame(width: Self.armSize, height: Self.armSize)
    }

    private var armDisc: some View {
        Color.clear
            .frame(width: Self.armSize, height: Self.armSize)
            .dsGlass(in: Circle(), tier: .ultraThin, interactive: true)
            .contentShape(Circle())
    }

    private func armGlyph(icon: String, current: Bool = false) -> some View {
        Image(safeSymbol: icon, fallback: icon)
            .font(TokensTypo.fixed(17, weight: .medium))
            .foregroundStyle(current ? TokensPalette.accent : TokensPalette.primary)
            .accessibilityHidden(true)
            .allowsHitTesting(false)
    }

    @ViewBuilder
    private var quickArm: some View {
        MapQuickCommandMenu(quickRequest: $quickRequest, barDragging: barDragging, armSize: Self.armSize)
    }

    @ViewBuilder
    private func pageDeck(pageWidth: CGFloat) -> some View {
        ZStack {
            MapWallpaperLayer(image: wallpaper.image,
                              position: HomeMode.wallpaperPosition(deckPos))
            ForEach(HomeMode.allCases.indices, id: \.self) { i in
                if abs(i - modeIndex) <= 1 {
                    let a = fade(i)
                    pageBody(HomeMode.allCases[i], pageWidth: pageWidth)
                        .frame(minWidth: pageWidth, maxWidth: pageWidth, alignment: .top)
                        .opacity(a >= 0.62 ? 0 : 1 - a * 1.6)
                        .allowsHitTesting(i == modeIndex)
                        .accessibilityHidden(i != modeIndex)
                }
            }
        }
    }

    @ViewBuilder
    private func pageBody(_ mode: HomeMode, pageWidth: CGFloat) -> some View {
        if mode == .now {
            nowLayer()
        } else {
            pageContent(mode)
                .frame(minWidth: pageWidth, maxWidth: pageWidth,
                       maxHeight: .infinity, alignment: .top)
                .ignoresSafeArea(edges: .bottom)
                .environment(\.stackBottomInset, Self.barTotal)
        }
    }

    @ViewBuilder
    private func nowLayer() -> some View {
        let d = data
        ZStack(alignment: .bottom) {
            mapCanvas(d)

            MapScaleView(anchorEdge: .leading, scope: mapScope)
                .padding(.leading, TokensSpacing.md)
                .padding(.top, TokensSpacing.sm)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .allowsHitTesting(false)


            nowCard(d)
                .padding(.horizontal, TokensSpacing.md)
                .padding(.bottom, Self.barTotal + 12)
                .frame(maxWidth: .infinity, alignment: .leading)


        }
        .overlayPreferenceValue(DrawerTopKey.self) { anchors in
            followsDrawer(d, top: anchors.first)
        }
        .mapScope(mapScope)
    }

    // Round 5 arbitration：原来这个菜单外观只暗示"选图层"（按钮只显示当前图层
    // 名字+上下箭头），但点开后除了 4 个图层选项还塞进了"全局刷新""此刻的光"
    // （regular 宽度下还有"新车况窗口"）——三类完全不同作用域的操作被合并进
    // 同一个外观单一的入口。现在这里只保留与外观一致的图层切换职责，其余三个
    // 操作拆到 moreMenu(_:) 这个独立、外观上就暗示"更多操作"的入口。
    func layerMenu(_ d: MapSpineData) -> some View {
        Menu {
            ForEach(MapSpineLayer.allCases) { l in
                Button {
                    TokensHaptic.select()
                    layerRaw = l.rawValue
                } label: {
                    Label(l.title, systemImage: l == layer ? "checkmark.circle.fill" : "circle")
                }
            }
        } label: {
            HStack(spacing: TokensSpacing.xs) {
                Text(layer.title)
                    .font(TokensTypo.caption)
                    .tracking(TokensTracking.label)
                Image(safeSymbol: "chevron.up.chevron.down", fallback: "chevron.down")
                    .font(TokensTypo.micro)
            }
            .foregroundStyle(TokensPalette.accent)
            .padding(.horizontal, TokensSpacing.snug)
            // Round 37: this capsule used to size purely to its caption-
            // font content (~24-26pt tall), while moreMenu right next to
            // it in the same HStack is an explicit 44pt tap circle - two
            // controls on the same row, same baseline, one at the HIG
            // minimum touch target and one well under it, with no design
            // reason for the gap. Height now matches moreMenu; the
            // capsule shape itself is unchanged (it still needs the
            // extra width for "layer name + chevron").
            .frame(minHeight: TokensSize.tap)
            .background(Capsule().fill(TokensPalette.fillSubtle))
            .overlay(Capsule().strokeBorder(TokensPalette.hairline,
                                            lineWidth: TokensHair.border))
            .contentShape(Capsule())
        }
        .accessibilityLabel(Text("图层：\(layer.title)"))
        .accessibilityHint(Text("点开：看哪一层、回到车"))
    }

    func moreMenu(_ d: MapSpineData) -> some View {
        Menu {
            Button {
                TokensHaptic.tap()
                Task { await RefreshLoop.shared.refreshAll() }
            } label: {
                Label("全局刷新", systemImage: "arrow.clockwise")
            }
            Button {
                TokensHaptic.tap()
                showSky = true
            } label: {
                Label(lightTitle(d), systemImage: "sun.max")
            }
        } label: {
            Image(safeSymbol: "ellipsis.circle", fallback: "ellipsis.circle")
                .font(TokensTypo.caption)
                .foregroundStyle(TokensPalette.accent)
                .padding(TokensSpacing.xs)
                .background(Circle().fill(TokensPalette.fillSubtle))
                .overlay(Circle().strokeBorder(TokensPalette.hairline, lineWidth: TokensHair.border))
                .frame(minWidth: TokensSize.tap, minHeight: TokensSize.tap)
                .contentShape(Circle())
        }
        .accessibilityLabel(Text("更多：重取数据、此刻的光"))
        // Round 7 arbitration: this hint used to promise "看哪一层" (that's
        // `layerMenu`, a separate adjacent control) and "回到车" (that's
        // `MapQuickButtons.recenterCar`, a different button entirely) -
        // neither action actually lives in this menu. Describe only what
        // opening this menu really shows.
        .accessibilityHint(Text("点开：全局刷新、此刻的光"))
    }


    private func lightTitle(_ d: MapSpineData) -> String {
        guard let sky = d.sky(at: skyDate) else { return "此刻的光" }
        return "此刻的光 · \(sky.phase.title)"
    }


    @ViewBuilder
    private func pageContent(_ mode: HomeMode) -> some View {
        switch mode {
        case .now: EmptyView()
        case .vehicle: VehicleView()
        case .charge: ChargeView()
        case .control: ControlView()
        case .trips: TripsEventsView()
        case .mine: MineView()
        }
    }








    func emptyNotice(_ text: String) -> some View { MapNotice(text: text) }

    @MainActor
    private func focusOn(_ f: AppStore.MapFocus) {
        withAnimation(TokensMotion.value) {
            camera = .camera(MapCamera(centerCoordinate: CLLocationCoordinate2D(latitude: f.lat,
                                                                              longitude: f.lng),
                                       distance: cameraDistance * 1.6,
                                       pitch: cameraPitch))
        }
        didCenterOnce = true
        ToastManager.shared.show(f.label.isEmpty ? "已移到事件位置" : f.label,
                                 icon: "mappin.and.ellipse")
        store.location.mapFocus = nil
    }


    @MainActor
    private func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        await store.fetchCore()
        if layer == .charge {
            await searchChargersIfNeeded()
        }
        isRefreshing = false
    }


    @MainActor
    private func searchChargersIfNeeded(force: Bool = false) async {
        guard let car = store.location.currentLocation else {
            return
        }
        let key = String(format: "%.4f,%.4f", car.coordinate.latitude, car.coordinate.longitude)
        if !force, key == chargerCenterKey, !chargers.isEmpty { return }
        chargerCenterKey = key

        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = "充电站"
        request.region = MKCoordinateRegion(center: car.coordinate,
                                            latitudinalMeters: 8000,
                                            longitudinalMeters: 8000)
        let search = MKLocalSearch(request: request)
        guard let response = try? await search.start() else {
            return
        }
        let found: [MapCharger] = response.mapItems.enumerated().map { idx, item in
            MapCharger(
                id: "c\(idx)-\(item.name ?? "")",
                coordinate: item.location.coordinate,
                name: item.name ?? "充电站",
                distanceMeters: item.location.distance(from: car),
                isEVCharger: item.pointOfInterestCategory == .evCharger
            )
        }
        let sorted = found.sorted { $0.distanceMeters < $1.distanceMeters }
        chargers = Array(sorted.prefix(60))
    }
}

