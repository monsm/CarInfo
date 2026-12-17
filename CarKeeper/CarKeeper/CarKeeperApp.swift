import SwiftUI
import UIKit


extension Notification.Name {
    static let pinConfirmed = Notification.Name("car_pin_confirmed")
    static let tempConfirmed = Notification.Name("car_temp_confirmed")
    static let didLogout = Notification.Name("didLogout")
    static let locationUpdated = Notification.Name("locationUpdated")
}


enum Deeplink: Hashable, CaseIterable {
    case vehicle, health, battery, dev, control, dashboard
    case trips, service, parking, emergency, score
    // Round 7 arbitration: Round 6 added a fourth 车辆 sub-tab (`HomeSub
    // .telemetry`, "参数") but never gave it a matching Deeplink case, so
    // Widgets/Siri/share sheets/`carkeeper://` URLs had no way to land on
    // it directly - confirmed missing by cross-checking every other
    // `HomeSub.vehicleTabs` entry (`.profile`/`.health`/`.service`) against
    // this enum, all three of which do have one.
    case telemetry
    case mine

    var key: String {
        switch self {
        case .vehicle: return "vehicle"
        case .health: return "health"
        case .battery: return "battery"
        case .dev: return "dev"
        case .control: return "control"
        case .dashboard: return "dashboard"
        case .trips: return "trips"
        case .service: return "service"
        case .parking: return "parking"
        case .emergency: return "emergency"
        case .score: return "score"
        case .telemetry: return "telemetry"
        case .mine: return "mine"
        }
    }

    init?(url: URL) {
        guard url.scheme?.lowercased() == "carkeeper" else { return nil }
        let raw = (url.host ?? url.path)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            .lowercased()
        guard !raw.isEmpty, let match = Self.allCases.first(where: { $0.key == raw }) else { return nil }
        self = match
    }
}


@main
struct CarKeeperApp: App {
    // 第三十一轮：主屏幕长按快捷操作必须靠场景代理接收，SwiftUI 的 App
    // 结构本身收不到——见 Features/QuickActions.swift 顶部注释核实的技术
    // 路径。这是本项目第一次引入 UIKit 生命周期桥接。
    @UIApplicationDelegateAdaptor(CarKeeperAppDelegate.self) private var appDelegate
    private let env = AppEnvironment()
    private var store: AppStore { env.store }
    private var nav: NavState { env.nav }
    // 第三十一轮核对时发现：下方 Round 30 生物识别锁屏代码引用了
    // `scenePhase`，但整个工程里都没有任何地方声明它——`CarKeeper_backup_
    // round31_start` 备份（本轮开工前的干净快照）里这段 Round 30 代码和这处
    // 缺失都不存在，说明这是本轮开工之后、在备份之外发生的改动，与本轮主
    // 快捷操作改动无关。按 Apple 官方写法补上这一行声明，否则整个 App 都
    // 无法通过编译——不补的话本轮新增的 Quick Actions 代码也无法被验证。
    @Environment(\.scenePhase) private var scenePhase


    init() {
        NotificationPresenter.shared.install()
    }

    var body: some Scene {
        WindowGroup {
            root
        }
        // Round 30：生物识别开关开启时，应用退到后台就把 isAppUnlocked 收回，
        // 回前台时 root 的 overlay 才会再次要求验证。这是 App 层读
        // scenePhase 的标准写法（该值会自动应用到所有 Scene——本项目只有
        // 手机单窗口，没有 iPad 分屏/Stage Manager 要考虑，不会有多 Scene 干扰）。
        .onChange(of: scenePhase) { _, phase in
            guard phase == .background, appLockEnabled, store.isLoggedIn,
                  AppLock.isAvailable() else { return }
            isAppUnlocked = false
        }
    }

    @State private var showSplash = true
    @AppStorage("carkeeper_onboarding_seen") private var onboardingSeen = false
    // Round 30：默认关闭——这是新的冷启动/前台恢复锁，和现有
    // `ControlStore.hasBiometricSetup`（控车指令确认用）是两个独立开关。
    @AppStorage("carkeeper_app_lock_enabled") private var appLockEnabled = false
    // 默认 true（不封锁），只在 onAppear/scenePhase 判断需要锁时才置 false，
    // 避免设备不支持/未登录时把用户死锁在验证页。
    @State private var isAppUnlocked = true

    private func openDeeplink(_ url: URL) {
        guard let link = Deeplink(url: url) else { return }
        // 第三十一轮：原来这里直接内联"未登录则暂存并提示"的判断，现在抽成
        // NavState.handle(_:)，好让主屏幕快捷操作（Features/QuickActions.swift
        // 的 handleQuickAction）也能复用同一套登录态判断，而不是另开一套。
        // 行为与之前完全一致（Round 5 arbitration 的原始意图未变）。
        nav.handle(link)
    }

    private func finishColdStart() async {
        guard store.isLoggedIn else {
            showSplash = false
            return
        }
        guard store.vehicle.cars.isEmpty else {
            showSplash = false
            return
        }
        let outcome = await store.bootstrap()
        // Round 12：只在真正的冷启动分支（内存里的 cars 列表还是空的）
        // 补查一次上次可能被系统杀掉进程而没确认到终态的指令，不在每次
        // onAppear 都查——bootstrap() 跑完后 vehicle.carId 已经就位。
        await CommandCenter.shared.resumePendingIfAny()
        if outcome == .networkFailure {
            TokensHaptic.warning()
            ToastManager.shared.show("数据加载失败，请检查网络后重试", icon: "wifi.exclamationmark")
        }
        showSplash = false
    }

    private var root: some View {
        Group {
            if showSplash {
                SplashView()
                    .ignoresSafeArea()
                    .task { await finishColdStart() }
            } else if !onboardingSeen && !store.isLoggedIn {
                OnboardingView()
            } else if store.isLoggedIn {
                MapShellView()
                    .environmentObject(nav)
                    .onReceive(ToastManager.shared.$currentItem) { item in
                        nav.currentToast = item
                    }
            } else {
                LoginView()
            }
        }
        .environment(env.store)
        .background { AppCanvas() }
        .onAppear {
            // Round 30：冷启动那一刻判断是否需要锁屏——只在开关开、已登录、
            // 设备确实支持且已录入生物识别时才置 false，否则保持默认的 true
            // （不封锁），避免设备不支持/未录入生物识别时把用户死锁在验证页。
            if appLockEnabled && store.isLoggedIn && store.control.canUseBiometric() {
                isAppUnlocked = false
            }
            // 第三十二轮：冷启动/App 被系统杀死后重新打开，也要把 Siri 指令
            // 留下的一次性反馈标记消费掉——不止靠下面 scenePhase 的 .active
            // 分支（见 root 修饰符链），因为冷启动这条路径上 scenePhase 的
            // 变化时序不如 onAppear 可靠。guard 在 consumePendingSiriFeedback()
            // 内部已经做了 isLoggedIn 判断，这里不用重复判断也不会出错，但
            // 显式写出来和上面几行的风格保持一致、意图更直白。
            if store.isLoggedIn {
                nav.consumePendingSiriFeedback()
            }
            if let c = store.location.currentLocation?.coordinate {
                Task {
                    await WeatherService.shared.refreshIfNeeded(coordinate: c)
                }
            }
            MemoryMonitor.shared.startMonitoring(interval: 10)
            Task { await ChargingStatusMonitor.shared.requestAuthorization() }
            _ = MaintenanceReminderScheduler.shared
            _ = InsuranceReminderScheduler.shared
            ChargingStatusMonitor.shared.startMonitoring()
        }
        .onOpenURL { url in
            openDeeplink(url)
        }
        // Round 5 arbitration：登录成功的那一刻把暂存的深链接消费掉，真正实现
        // "登录后带你去原本想去的地方"，而不是让它从 openDeeplink 里被静默丢弃。
        .onChange(of: store.isLoggedIn) { _, loggedIn in
            guard loggedIn, let link = nav.pendingDeeplink else { return }
            nav.pendingDeeplink = nil
            nav.openMode(for: link)
        }
        .onReceive(NotificationCenter.default.publisher(for: .locationUpdated)) { _ in
            guard let c = store.location.currentLocation?.coordinate else { return }
            Task { await WeatherService.shared.refreshIfNeeded(coordinate: c) }
        }
        // 第三十二轮：Siri 指令（锁车/解锁/开空调/关空调）在后台静默执行，
        // 用户当时往往不在 App 里；真正回到前台（scenePhase 变为 .active）
        // 时消费一次性标记，用已有的 ToastManager 提示结果，并复用
        // nav.handle(.control) 把用户带到车控页——与第三十一轮主屏幕快捷
        // 操作的跳转方式（NavState.handle(.control)）完全一致，不新造机
        // 制。寻车（RemoteSearchCar）不落这个标记，评估见
        // SiriShortcuts.swift findCar() 的注释与 REFACTOR_SUMMARY.md 第
        // 三十二轮。
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            nav.consumePendingSiriFeedback()
        }
        // Round 30：生物识别锁屏——只在"已登录 + 开关开 + 本次尚未解锁"时覆盖在
        // 整个内容之上；不传 onCancel，因为这一层没有"取消后去哪里"——和银行
        // App 一样，验证不过就停在这一屏。每一次求值都实时调 canUseBiometric()，
        // 若用户在后台期间关闭了设备的 Face ID/Touch ID，回前台时这一条会因
        // 条件不满足而不显示，直接放用户进入（宁可把锁死风险降到最低，和
        // `BiometricLock.swift` 自带的 canEvaluatePolicy 失败分支是同一个原则）。
        .overlay {
            if !showSplash, store.isLoggedIn, appLockEnabled, !isAppUnlocked,
               AppLock.isAvailable() {
                BiometricLockOverlay(isAuthenticated: $isAppUnlocked, allowPasscode: true)
            }
        }
        // 后台快照隐私遮罩：iOS 在 App 进入后台时会截一张图放进任务
        // 切换器，盖住内容，避免地址、电量、VIN 等留在系统快照里
        // （2026-12 审计 SEC-6）。
        // 只在 .background 出现：.inactive 在 App 仍于前台时也会发生
        // （来电、控制中心、下拉通知），此前 `!= .active` 会在这些
        // 场景给前台盖一层硬黑屏（2026-12 复核 B1-MASK-1）。
        .overlay {
            if scenePhase == .background {
                ZStack {
                    TokensPalette.scrim.ignoresSafeArea()
                    Image(safeSymbol: "lock.fill", fallback: "lock.fill")
                        .font(TokensTypo.fixed(44))
                        .foregroundStyle(TokensPalette.secondary)
                        .accessibilityHidden(true)
                }
            }
        }
    }
}

final class NavState: ObservableObject, @unchecked Sendable {
    static let shared = NavState()
    @Published var currentToast: (text: String, icon: String)? = nil
    @Published var homeSub: HomeSub? = nil
    @Published var pendingDeeplink: Deeplink? = nil
    // 第三十一轮：主屏幕快捷操作预置的"待确认指令"。由 QuickActions.swift
    // 的 handleQuickAction(_:) 写入，由 ControlView 在车控页出现时读取并
    // 清空——指令真正发送仍要走 ControlView 既有的 ControlCommandFlow
    // （PIN/生物识别确认），这里只是预置、不代为执行。
    @Published var pendingQuickAction: QuickActionKind? = nil

    private init() {}

    func openMode(_ mode: HomeMode, sub: HomeSub? = nil) {
        UserDefaults.standard.set(mode.rawValue, forKey: HomeMode.storageKey)
        homeSub = sub
    }

    func openMode(for link: Deeplink) {
        let to = HomeMode.destination(for: link)
        openMode(to.mode, sub: to.sub)
    }

    // 第三十二轮：消费 SiriShortcuts.swift 的 SiriActionFeedback 一次性
    // 标记——Siri 指令后台静默执行完，下次真正回到前台时用 toast 告诉用户
    // 刚执行了什么、结果如何，并像主屏幕快捷操作一样导航到车控页。只在
    // 已登录时处理，避免还在登录页/引导页就被导航打断。
    @MainActor
    func consumePendingSiriFeedback() {
        guard AppStore.shared.isLoggedIn,
              let feedback = SiriActionFeedback.consumePending() else { return }
        let text = feedback.success ? "Siri 刚执行了「\(feedback.name)」：成功"
                                     : "Siri 刚执行了「\(feedback.name)」：失败"
        ToastManager.shared.show(text,
                                 icon: feedback.success ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
        handle(.control)
    }

    // 第三十一轮：从 CarKeeperApp.openDeeplink(_:) 抽出来的登录态判断，供
    // carkeeper:// 深链接与主屏幕快捷操作共用同一套逻辑。
    // Round 5 arbitration：原来未登录时两个 guard 都是静默 return，深链接
    // （Widget/Siri/系统分享等传入）直接被丢弃，登录成功后也不会把用户带回
    // 原本想去的目的地。改成暂存到 pendingDeeplink，并提示用户，等
    // isLoggedIn 变为 true 后在 root 的 onChange 里消费。
    @MainActor
    func handle(_ link: Deeplink) {
        guard AppStore.shared.isLoggedIn else {
            pendingDeeplink = link
            ToastManager.shared.show("请先登录，登录后将带你去「\(HomeMode.destination(for: link).mode.title)」",
                                     icon: "arrow.right.circle")
            return
        }
        openMode(for: link)
    }
}



struct MapShellView: View {
    @StateObject private var nav = NavState.shared
    @Environment(AppStore.self) private var store
    @State private var lowBatteryArmed = true


    private var mapStack: some View {
        NavigationStack {
            MapSpineView()
        }
            .onReceive(NotificationCenter.default.publisher(for: .locationUpdated)) { _ in
                let energy = VM.energy(store.caches, store.vehicle.car)
                if energy.socKnown, energy.socPct < 20, lowBatteryArmed {
                    lowBatteryArmed = false
                    ToastManager.shared.show("电量低于 20%", icon: "battery.25")
                } else if energy.socKnown, energy.socPct >= 20 {
                    lowBatteryArmed = true
                }
            }
    }

    var body: some View {
        mapStack
        .tint(TokensPalette.ambient)
        .task {
            if store.vehicle.cars.isEmpty {
                await store.bootstrap()
            }
            RefreshLoop.shared.start()
            KeepAwake.shared.start()
        }
        .accessibilityLabel(Text("地图主屏"))
        // Round 6 IA 重设计：车辆已并入底部模式条（见 HomeMode.swift），
        // 不再需要"车辆档案要走左侧单独入口"这条例外说明——这条无障碍提示
        // 现在准确描述新结构：模式条包含全部六个模块，左侧图标是"回到现在/
        // 地图"的快捷方式，不是唯一入口。
        .accessibilityHint(Text("底部模式条可以切换现在、车控、充电、车辆、出行、我的；" +
                                "左侧图标快捷回到现在/地图，右侧图标是车控快捷指令"))
        .accessibilitySortPriority(0)
        .overlay(alignment: .top) {
            if store.networkStatus != .online {
                NetworkStatusIndicator(status: store.networkStatus)
            }
        }
    }
}


struct NetworkStatusIndicator: View {
    let status: AppStore.NetworkStatus
    var body: some View {
        Text("网络: " + status.rawValue).font(TokensTypo.caption).foregroundStyle(TokensPalette.secondary)
    }
}

struct ToastView: View {
    let text: String
    let icon: String?
    var body: some View {
        HStack(spacing: TokensSpacing.sm) {
            if let icon = icon { Image(safeSymbol: icon, fallback: icon).accessibilityHidden(true) }
            Text(text)
        }
        .padding(.horizontal, TokensSpacing.md).padding(.vertical, TokensSpacing.sm)
        .dsGlassRounded(TokensRadius.medium, tier: .ultraThin, interactive: false)
        .foregroundStyle(TokensInk.primary)
    }
}


