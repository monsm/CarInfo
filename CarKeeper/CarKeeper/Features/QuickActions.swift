import SwiftUI
import UIKit

// 第三十一轮：主屏幕长按快捷操作（Home Screen Quick Actions）。
//
// 技术路径核实：从 iOS 13 起，所有采用 SwiftUI `App` 协议（WindowGroup）的
// App 在运行时都是 UIScene 生命周期——主屏幕快捷操作被系统投递给"场景代理"
// （`UIWindowSceneDelegate` 的 `windowScene(_:performActionFor:completionHandler:)`
// 处理热启动/后台唤醒，冷启动走 `scene(_:willConnectTo:options:)` 里的
// `connectionOptions.shortcutItem`），不会落到 SwiftUI `App` 结构体本身或任何
// `.onOpenURL`/`.onContinueUserActivity` 之类的纯 SwiftUI 修饰符上。这一点经
// Apple 开发者论坛 2020-2025 年的多次确认帖、以及 2025-2026 年的现行教程
// （tanaschita.com《How to use SceneDelegate in SwiftUI》等）交叉核实，没有
// 发现 iOS 26 引入了更新的纯 SwiftUI 原生替代 API——必须桥接一个轻量级
// `UIApplicationDelegate`，通过 `application(_:configurationForConnecting:)`
// 指定一个自定义场景代理类来接收这个回调。本文件就是这层最小桥接。
//
// 本项目此前（第二十八轮之前）完全是纯 SwiftUI `@main App` 结构、零 UIKit
// 生命周期桥接（见 CarKeeperApp.swift 的 ripgrep 核对结果：未搜到任何
// UIApplicationDelegate/SceneDelegate/performActionFor 痕迹）。新增这两个
// NSObject 子类不新建 target、不需要任何额外签名权限或 entitlements，纯代码
// 层面即可完成。

/// 快捷操作的种类。与 Siri 指令（见 SiriShortcuts.swift 的
/// LockCarIntent/UnlockCarIntent/OpenAirIntent/FindCarIntent）保持同一套
/// 真实车控指令名与中文术语（"锁车"/"解锁"/"开空调"/"寻车"），图标也直接
/// 复用 CarKeeperShortcuts 里已经选定的 systemImageName，保持第十九轮、
/// 第二十轮已确立的图标与术语口径一致。
enum QuickActionKind: String, CaseIterable {
    case lockCar
    case unlockCar
    case openAir
    case findCar

    /// 真实车控指令名——与 SiriCarController.lock/air/findCar 内部发出的
    /// 指令、ControlView.swift 的 hero/mainCommands 列表完全一致
    /// （8 个真实指令见 API-FIELD-MAP.md）。
    var cmdKey: String {
        switch self {
        case .lockCar: return "LockDoor"
        case .unlockCar: return "UnLockDoor"
        case .openAir: return "OpenAir"
        case .findCar: return "RemoteSearchCar"
        }
    }

    var displayName: String {
        switch self {
        case .lockCar: return "锁车"
        case .unlockCar: return "解锁"
        case .openAir: return "开空调"
        case .findCar: return "远程寻车"
        }
    }

    /// 开空调固定走 22℃，与 SiriCarController.air(on:temperature:) 的默认值
    /// 一致；快捷操作没有自己的温度输入界面，所以不走 ACStepperView 温度
    /// 确认步（与 ControlView 一键场景 ControlScenesCard 的既有口径一致：
    /// 预设温度的指令跳过二次确认温度这一步）。
    var temp: Int? { self == .openAir ? 22 : nil }
    var skipTempConfirm: Bool { self == .openAir }

    /// 与 SiriShortcuts.swift CarKeeperShortcuts 里已经选定的
    /// systemImageName 保持一致，同时也是 project.yml 里
    /// UIApplicationShortcutItemIconSymbolName 要填的值。
    var systemImageName: String {
        switch self {
        case .lockCar: return "lock.fill"
        case .unlockCar: return "lock.open.fill"
        case .openAir: return "fan.fill"
        case .findCar: return "speaker.wave.2.fill"
        }
    }

    /// UIApplicationShortcutItem.type 字符串，project.yml 的
    /// UIApplicationShortcutItems 必须与此一一对应。
    var shortcutType: String { "com.you.CarKeeper.quickaction.\(rawValue)" }

    init?(shortcutType: String) {
        guard let match = Self.allCases.first(where: { $0.shortcutType == shortcutType }) else { return nil }
        self = match
    }
}

/// 快捷操作的统一入口：导航到车控页 + 预置一条"待确认"的指令。
///
/// 保守方案说明（本轮的核心风险取舍）：没有真机/编译器环境验证主屏幕长按
/// 的真实触发效果，而车控指令（锁车/解锁/开空调）又是安全敏感操作，所以
/// 这里不做"冷启动即自动执行指令"的完整自动化——只是把 ControlRequest
/// 预置好并打开车控页，真正的指令发送仍然要走 ControlView 已有的
/// ControlCommandFlow（PIN 或生物识别确认后才 fire()），与用户手动点击车控
/// 页按钮完全同一条路径、同一套"是否已登录/已绑定车辆/数据是否加载完成"
/// 的既有保护（store.vehicle.carId 为空时 ControlCommandFlow.start() 已有
/// "请先选择车辆"提示，不会在冷启动数据未加载完成时裸发指令）。
///
/// 登录态判断直接复用 NavState.handle(_:)——与 carkeeper:// 深链接、Siri
/// 深链接共用同一套"未登录则记存 pendingDeeplink 并提示、登录后自动跳转"
/// 逻辑，不新开一套判断分支。
@MainActor
func handleQuickAction(_ kind: QuickActionKind) {
    NavState.shared.handle(.control)
    NavState.shared.pendingQuickAction = kind
}

// MARK: - UIKit 桥接（主屏幕快捷操作系统投递的必经路径）

/// 轻量 AppDelegate：唯一职责是把场景代理类指向下面的
/// CarKeeperSceneDelegate，别的生命周期回调都不接管——CarKeeperApp.swift
/// 既有的 bootstrap/RefreshLoop/KeepAwake 等初始化流程不受影响。
final class CarKeeperAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                      configurationForConnecting connectingSceneSession: UISceneSession,
                      options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let config = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        config.delegateClass = CarKeeperSceneDelegate.self
        return config
    }
}

/// 场景代理：只处理快捷操作投递，不干预 SwiftUI 对窗口内容的托管——
/// WindowGroup 的内容渲染仍完全由 SwiftUI 自己管理。
final class CarKeeperSceneDelegate: NSObject, UIWindowSceneDelegate {
    /// 冷启动：App 刚被快捷操作拉起，AppStore 的登录态恢复/bootstrap 还没
    /// 跑完。这里只记录意图，不在此处发指令。
    func scene(_ scene: UIScene,
               willConnectTo session: UISceneSession,
               options connectionOptions: UIScene.ConnectionOptions) {
        guard let item = connectionOptions.shortcutItem,
              let kind = QuickActionKind(shortcutType: item.type) else { return }
        Task { @MainActor in handleQuickAction(kind) }
    }

    /// 热启动/后台唤醒：App 已经跑过 bootstrap，直接导航+预置指令即可。
    func windowScene(_ windowScene: UIWindowScene,
                      performActionFor shortcutItem: UIApplicationShortcutItem,
                      completionHandler: @escaping (Bool) -> Void) {
        guard let kind = QuickActionKind(shortcutType: shortcutItem.type) else {
            completionHandler(false)
            return
        }
        Task { @MainActor in handleQuickAction(kind) }
        completionHandler(true)
    }
}
