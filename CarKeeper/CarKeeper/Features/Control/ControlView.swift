import SwiftUI


struct ControlView: View {
    @Environment(AppStore.self) private var store


    // funCode 是车端能力位图。语义未确认的键不做门控（未知 = 显示），
    // 只隐藏能力位明确为 0 的控件，避免让用户去做一个车端不支持的动作。
    private var features: CarFeatures? { store.vehicle.carFeatures }
    private var isNEV: Bool { store.vehicle.isNEV }
    private var airCapKey: String { isNEV ? "bbAirBtn" : "airBtn" }
    private var supportsAir: Bool { supports(airCapKey) }

    private func supports(_ key: String) -> Bool {
        features?.capability(key, isNEV: isNEV) ?? true
    }

    private let allHero: [(key: String, name: String, symbol: String, cap: String)] = [
        ("LockDoor", "锁车", "lock.fill", "doorBtn"),
        ("UnLockDoor", "解锁", "lock.open.fill", "doorBtn")
    ]
    private let allMainCommands: [(key: String, name: String, symbol: String, note: String?)] = [
        ("OpenAir", "开启空调", "snowflake", "需设置温度"),
        ("CloseAir", "关闭空调", "power", nil)
    ]
    private let allMoreCommands: [(key: String, name: String, symbol: String, note: String?, cap: String)] = [
        ("FlashLight", "闪灯", "lightbulb", nil, "lightBtn"),
        ("Whistle", "鸣笛", "speaker.wave.2", nil, ""),
        ("RemoteSearchCar", "远程寻车", "location", nil, ""),
        ("UpCarCondition", "刷新车况", "arrow.clockwise", "让车端立刻上报一次状态", "statusBtn")
    ]
    private let allPresetScenes: [ControlScenesCard.ScenePreset] = [
        ControlScenesCard.ScenePreset(key: "winterPreheat", name: "冬天预热", symbol: "snowflake",
                    commands: ["OpenAir"], temp: 26,
                    note: "开启空调 26℃"),
        ControlScenesCard.ScenePreset(key: "summerCool", name: "夏天降温", symbol: "sun.max.fill",
                    commands: ["OpenAir"], temp: 18,
                    note: "开启空调 18℃"),
        ControlScenesCard.ScenePreset(key: "lockAll", name: "一键锁车", symbol: "lock.fill",
                    commands: ["LockDoor"], temp: nil,
                    note: "发一条「锁车」")
    ]

    private var hero: [(key: String, name: String, symbol: String)] {
        allHero.filter { supports($0.cap) }.map { ($0.key, $0.name, $0.symbol) }
    }
    private var mainCommands: [(key: String, name: String, symbol: String, note: String?)] {
        supportsAir ? allMainCommands : []
    }
    private var moreCommands: [(key: String, name: String, symbol: String, note: String?)] {
        allMoreCommands.filter { $0.cap.isEmpty || supports($0.cap) }
            .map { ($0.key, $0.name, $0.symbol, $0.note) }
    }
    private var presetScenes: [ControlScenesCard.ScenePreset] {
        allPresetScenes.filter { scene in
            scene.commands.contains("OpenAir") ? supportsAir : supports("doorBtn")
        }
    }

    @ObservedObject private var commands = CommandCenter.shared
    private var busy: Bool { commands.busy }
    private var running: ControlRun? { commands.running }
    private var lastResult: ControlRun? { commands.lastResult }
    private var showResult: Bool { commands.showResult }

    @State private var showMoreCommands = true
    @State private var request: ControlRequest?
    @State private var pendingQuickAction: NavState.QuickActionKind?
    @State private var doorPart: CarPart?

    private var bodyDetail: BodyState? {
        BodyState(control: ciVal(store.caches, "control"),
                  windowsSupported: supports("StateWindow"))
    }
    @MainActor
    private var cards: [StackCard] {
        var out = HomeMode.control.headCards
        let carSel = VM.carSel(store.vehicle.cars, store.vehicle.carId)
        out.append(StackCard(id: "body", title: "车身",
                             at: store.cacheTime("control"),
                             content: AnyView(
            ControlVehicleHeaderCard(
                bodyDetail: bodyDetail,
                carOptions: carSel.options,
                carIndex: carSel.index,
                carCount: carSel.count,
                onSelectCar: { store.selectCar($0) },
                onTapPart: { onCarPartTap($0) }
            ))))
        // Round 8 redesign (information-completeness fix): `VM.comfortStatus`
        // has computed AC/seat-heat/seat-vent/PM2.5/cabin-vs-outdoor-temp/
        // purifier data since round 2, but nothing in the Control page ever
        // rendered it - a driver issuing an AC command here had no way to
        // see the car's *current* comfort state first. Placed right after
        // the body card, before the command list, since this is exactly
        // where that context is useful.
        let comfort = VM.comfortStatus(store.caches)
        out.append(StackCard(id: "comfort", title: "舒适",
                             at: store.cacheTime("control"),
                             content: AnyView(ControlComfortCard(comfort: comfort))))
        // Round 11 follow-up (data-mining UI hookup): `VM.tyreStatus` has
        // computed per-tyre pressure/temperature since round 6 and
        // `AN.tyreAsymmetry` + `TyreHistoryStore` have been live since
        // round 11 (AppStore.swift already records into the history store
        // on every control-cache refresh) - but neither ever had a UI
        // home. Placed right after the comfort card, same control-cache
        // family as "body"/"comfort" above it.
        let tyreModel = VM.tyreStatus(store.caches)
        let typedControlForTyreCard = CAControlStatus(FlexObject(ciVal(store.caches, "control")))
        let tyreAsym = AN.tyreAsymmetry(lf: typedControlForTyreCard?.leftFrontTireTemperature,
                                        rf: typedControlForTyreCard?.rightFrontTireTemperature,
                                        lr: typedControlForTyreCard?.leftRearTireTemperature,
                                        rr: typedControlForTyreCard?.rightRearTireTemperature)
        out.append(StackCard(id: "tyre", title: "胎压",
                             at: store.cacheTime("control"),
                             content: AnyView(TyreCard(tyre: tyreModel, asymmetry: tyreAsym))))
        out.append(StackCard(id: "commands", title: "指令",
                             value: running == nil ? nil : "执行中", cls: "acc",
                             content: AnyView(commandCard)))
        out.append(StackCard(id: "scenes", title: "一键场景",
                             value: (busy || running != nil) ? "执行中" : nil, cls: "acc",
                             content: AnyView(ControlScenesCard(
                                scenes: presetScenes, busy: busy, running: running,
                                onSelect: onPresetScene))))
        out.append(StackCard(id: "history", title: "执行记录",
                             content: AnyView(ControlHistoryCard(runs: store.control.commandHistory))))
        return out
    }

    var body: some View {
        StackPageView(accent: HomeMode.control.accent, label: "车控", cards: cards)
        .controlCommandFlow($request)
        // Round 4：标题原来用的是被点那扇门的名字（比如"左前门"），但下面两个按钮
        // 发出去的都是整车锁车/解锁指令，不是针对那一扇门——标题暗示了一种不存在的
        // 精细控制。换成固定的"车门"，和下面 message 里"只有整车上锁与解锁"对得上。
        .confirmationDialog("车门",
                            isPresented: Binding(get: { doorPart != nil },
                                                 set: { if !$0 { doorPart = nil } }),
                            titleVisibility: .visible) {
            Button("锁车") { onCmd("LockDoor") }
            Button("解锁") { onCmd("UnLockDoor") }
            Button("取消", role: .cancel) { }
        } message: {
            Text("没有单独开一扇门的指令，只有整车上锁与解锁。")
        }
        .refreshable {
            await refreshControlCache()
        }
        .dsPageTitle("车控")
            .accessibilityLabel(Text("车控"))
            .accessibilityHint(Text("锁车、解锁、空调、座椅加热"))

        .onAppear {
            commands.clearIfIdle()
            if store.control.cache == nil {
                Task { await refreshControlCache() }
            }
            consumePendingQuickAction()
        }
        // 第三十一轮：主屏幕快捷操作在 App 已经处于前台/车控页已经挂载时
        // （热启动/后台唤醒）会直接改 NavState.pendingQuickAction，上面的
        // onAppear 不会重新触发——这里补一路 onReceive 兜底，覆盖"已经停在
        // 车控页，再次长按图标点同一个/另一个快捷操作"的场景。
        .onReceive(NavState.shared.$pendingQuickAction) { _ in
            Task { @MainActor in consumePendingQuickAction() }
        }
        .onChange(of: commands.running == nil) { oldValue, newValue in
            if oldValue == false, newValue, !busy, let kind = pendingQuickAction {
                pendingQuickAction = nil
                request = ControlRequest(key: kind.cmdKey, name: kind.displayName,
                                         temp: kind.temp, skipTempConfirm: kind.skipTempConfirm)
            }
        }
        .onDisappear {
            commands.showResult = false
        }
        .sheet(isPresented: Binding(get: { commands.showResult },
                                    set: { commands.showResult = $0 })) {
            resultSheet
        }
    }

    // 第三十一轮：消费主屏幕快捷操作预置的待确认指令——只负责把它转成
    // 既有的 ControlRequest 并走已有的 ControlCommandFlow（PIN/生物识别
    // 确认后才真正 fire()），不代为执行、不新开一套反馈 UI。
    private func consumePendingQuickAction() {
        guard let kind = NavState.shared.pendingQuickAction else { return }
        NavState.shared.pendingQuickAction = nil
        guard !busy, running == nil else {
            pendingQuickAction = kind
            return
        }
        request = ControlRequest(key: kind.cmdKey, name: kind.displayName,
                                 temp: kind.temp, skipTempConfirm: kind.skipTempConfirm)
    }

    private func onPresetScene(_ scene: ControlScenesCard.ScenePreset) {
        guard !busy, running == nil else { return }
        guard let cmd = scene.commands.first else { return }
        // Round 7 arbitration: scenes already carry a fixed temp (and the
        // card's own footer promises "每个场景一条指令，先验身再发") - skip
        // the redundant ACStepperView confirm step that used to contradict
        // that "one command" wording for every AC-based preset scene.
        request = ControlRequest(key: cmd, name: scene.name, temp: scene.temp,
                                 skipTempConfirm: scene.temp != nil)
    }

    private func onCarPartTap(_ part: CarPart) {
        if let key = part.commandKey {
            onCmd(key)
            return
        }
        guard supports("doorBtn") else {
            ToastManager.shared.show("该车不支持远程车门控制", icon: "lock.slash")
            return
        }
        doorPart = part
    }


    private func runningCard(_ run: ControlRun) -> some View {
        HStack(spacing: TokensSpacing.snug) {
            ProgressView()
                .controlSize(.regular)
                .tint(TokensPalette.ambient)
            VStack(alignment: .leading, spacing: TokensSpacing.xs) {
                Text(run.name).font(TokensTypo.headline)
                Text(run.progress.isEmpty ? "等待车辆响应…" : run.progress)
                    .font(TokensTypo.caption).foregroundStyle(TokensPalette.secondary)
            }
            Spacer()
        }
        .dsSurface(padding: TokensSpacing.lg, radius: TokensRadius.medium)
    }

    @ViewBuilder
    private var commandCard: some View {
        if let run = running { runningCard(run) }
        commandGroup
    }

    private var commandGroup: some View {
        DSGroup(title: "还能做什么",
                trailing: busy || running != nil ? "执行中" : nil,
                trailingCls: "acc",
                footer: "超时标为「待确认」") {
            ForEach(Array(mainCommands.enumerated()), id: \.offset) { idx, item in
                DSGroupRow(showsSeparator: idx < mainCommands.count - 1 || showMoreCommands) {
                    cmdRow(item)
                }
            }
            if showMoreCommands {
                ForEach(Array(moreCommands.enumerated()), id: \.offset) { idx, item in
                    DSGroupRow(showsSeparator: idx < moreCommands.count - 1) {
                        cmdRow(item)
                    }
                }
            }
            DSGroupRow(showsSeparator: false) {
                Button {
                    withAnimation(TokensMotion.press) { showMoreCommands.toggle() }
                } label: {
                    HStack(spacing: TokensSpacing.sm) {
                        // Round 36: this used to swap between two distinct
                        // SF Symbols (chevron.up/chevron.down) with no
                        // transition, while HealthDataView's identical
                        // expand/collapse affordance rotates one symbol
                        // 180° - two different animation languages for the
                        // same gesture, trained in two different pages.
                        // Unified to the rotating single-symbol version.
                        Image(safeSymbol: "chevron.down", fallback: "chevron.down")
                            .font(TokensTypo.footnote.weight(.bold))
                            .foregroundStyle(TokensPalette.tertiary)
                            .rotationEffect(.degrees(showMoreCommands ? 180 : 0))
                            .animation(TokensMotion.tap, value: showMoreCommands)
                        Text(showMoreCommands ? "收起" : "更多指令")
                            .font(TokensTypo.footnote)
                            .foregroundStyle(TokensPalette.ambient)
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: TokensSpacing.row)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func cmdRow(_ item: (key: String, name: String, symbol: String, note: String?)) -> some View {
        DSRow(icon: item.symbol, title: item.name, subtitle: item.note, showsChevron: true) {
            onCmd(item.key)
        }
        .disabled(busy || running != nil)
        .opacity(busy || running != nil ? 0.45 : 1)
    }

    private func onCmd(_ key: String) {
        guard !busy, running == nil else { return }
        guard !store.vehicle.carId.isEmpty else {
            ToastManager.shared.show("请先选择车辆", icon: "car.fill"); return
        }
        guard CommandCapability.isSupported(key, features: features, isNEV: isNEV) else {
            ToastManager.shared.show("该车不支持此操作", icon: "lock.slash")
            return
        }
        // Round 4：UpCarCondition（"刷新车况"）只是让车端重新上报一次状态，不改变
        // 车辆本身——MapQuickCommandMenu.swift 里这条命令早就标了
        // `changesState: false`、直接发不弹 PIN/FaceID；但车控页这里原来对所有指令
        // 一视同仁，走的是同一套 ControlCommandFlow 验证弹窗。同一条指令、同一个
        // 用户，在地图快捷菜单点一下就发出去，切到车控页点同一行却要先验 PIN——
        // 这里补上同样的例外，两处行为对齐。
        if key == "UpCarCondition" {
            Task { await refreshConditionDirect() }
            return
        }
        request = ControlRequest(key: key, name: nameOf(key))
    }

    private func refreshConditionDirect() async {
        let ok = await store.control.sendControlCommand("UpCarCondition", carId: store.vehicle.carId,
                                                         isLoggedIn: store.isLoggedIn)
        TokensHaptic.result(ok)
        ToastManager.shared.show(ok ? "车况已刷新" : "刷新失败",
                                 icon: ok ? "arrow.clockwise" : "exclamationmark.triangle.fill")
    }


    @ViewBuilder
    private var resultSheet: some View {
        if let r = lastResult {
            VStack(alignment: .leading, spacing: TokensSpacing.md) {
                HStack {
                    Text(r.name).font(TokensTypo.title3)
                    Spacer()
                    DSChip(text: r.resultText, cls: r.resultCls)
                }
                if !r.progress.isEmpty {
                    Text(r.progress).font(TokensTypo.caption).foregroundStyle(TokensPalette.secondary)
                }
                DSGroup(title: "执行详情") {
                    if !r.handleCode.isEmpty {
                        DSGroupRow {
                            DSKeyValueRow(key: "错误码", value: r.handleCode, valueCls: "bad")
                        }
                    }
                    DSGroupRow { DSKeyValueRow(key: "发起时间", value: r.startedAt) }
                    DSGroupRow { DSKeyValueRow(key: "完成时间", value: r.finishTime) }
                    DSGroupRow(showsSeparator: false) {
                        DSKeyValueRow(key: "任务 ID", value: r.taskId.isEmpty ? "--" : r.taskId)
                    }
                }
                Spacer()
            }
            .padding(TokensSpacing.xl)
        }
    }

    private func nameOf(_ key: String) -> String {
        allHero.first { $0.key == key }?.name
        ?? allMainCommands.first { $0.key == key }?.name
        ?? allMoreCommands.first { $0.key == key }?.name
        ?? key
    }

    private func refreshControlCache() async {
        try? await store.refreshControl()
    }
}
