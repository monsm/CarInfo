import SwiftUI
import AppIntents
import Foundation
import LocalAuthentication



// MARK: - 第三十二轮：Siri 指令执行后的反馈闭环
//
// 背景（读 ControlStore.swift / Models/Analysis+Habits.swift 核实的真实情况）：
// `store.control.commandHistory` 只在内存里，App 每次启动都会被清空（见
// Analysis+Habits.swift round 11 注释："tripHistory/commandHistory/
// energyHistory... 是内存态，每次启动都会重置"）。Siri 指令在
// `openAppWhenRun: false` 下后台静默执行，执行完那条进程很可能在用户下次
// 真正点开 App 图标前就被系统回收——届时 `commandHistory` 是一个全新的空
// 列表，`ControlHistoryCard`（Features/Control/ControlHistorySection.swift）
// 确实"已经有展示能力"，但光把用户导航到它那里，不保证那条记录还在。
// 所以反馈闭环不能只做"导航"，还要单独落一份能跨进程存活的小标记——用
// `UserDefaults`（真机上就是沙盒里的 plist，进程重启不受影响），只存
// 本轮需要的三个标量，不去动 `commandHistory`/`addCommandHistory` 本身。
struct SiriActionFeedback {
    private static let pendingKey = "carkeeper_siri_feedback_pending"
    private static let nameKey = "carkeeper_siri_feedback_name"
    private static let successKey = "carkeeper_siri_feedback_success"

    static func record(name: String, success: Bool) {
        let d = UserDefaults.standard
        d.set(true, forKey: pendingKey)
        d.set(name, forKey: nameKey)
        d.set(success, forKey: successKey)
    }

    /// 读取并消费一次性标记（读完即清掉），避免同一条反馈被重复提示。
    static func consumePending() -> (name: String, success: Bool)? {
        let d = UserDefaults.standard
        guard d.bool(forKey: pendingKey), let name = d.string(forKey: nameKey) else { return nil }
        let success = d.bool(forKey: successKey)
        d.removeObject(forKey: pendingKey)
        d.removeObject(forKey: nameKey)
        d.removeObject(forKey: successKey)
        return (name, success)
    }
}

@MainActor
struct SiriCarController {
    static let shared = SiriCarController()

    enum Outcome: Sendable {
        case notLoggedIn
        case noPin
        case authFailed
        case sent
        case failed(String)
    }

    /// Siri 可以在 App 后台静默触发控车指令。设备不在手上时，仅凭“知道
    /// Siri 口令”就能开车门是不可接受的，所以发送前必须过一次本机设备
    /// 所有者验证（Face ID / Touch ID / 设备密码，系统自动选可用的那个）。
    private func authenticate() async -> Bool {
        let ctx = LAContext()
        var error: NSError?
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            return false
        }
        return await withCheckedContinuation { cont in
            ctx.evaluatePolicy(.deviceOwnerAuthentication,
                               localizedReason: "通过 Siri 控制车辆前，需要确认是你本人") { ok, _ in
                cont.resume(returning: ok)
            }
        }
    }

    func lock(locked: Bool) async -> Outcome {
        // 真实的车控指令集只有 8 个（见 API-FIELD-MAP.md）：UpCarCondition / LockDoor /
        // UnLockDoor / CloseAir / OpenAir / FlashLight / Whistle / RemoteSearchCar。
        // 这里原来发的是 "CentralLock"/"CentralUnlock"，车端根本不认，Siri "锁车"/"解锁"
        // 指令此前一直静默失败。改成与 ControlView/MapQuickCommandMenu 一致的真实指令名。
        await send(cmd: locked ? "LockDoor" : "UnLockDoor",
                   name: locked ? "锁车" : "解锁")
    }

    func air(on: Bool, temperature: Int = 22) async -> Outcome {
        if on {
            return await send(cmd: "OpenAir", name: "开空调", temperature: temperature)
        } else {
            return await send(cmd: "CloseAir", name: "关空调")
        }
    }

    func findCar() async -> Outcome {
        // 同上："HornLight" 不是真实指令。App 里"寻车"统一对应 RemoteSearchCar
        // （鸣笛+闪灯一起触发，ControlView.swift / MapQuickCommandMenu.swift 都这么叫），
        // 不是只鸣笛的 Whistle。
        // 第三十二轮评估：寻车是"人已经在车旁边找车"的场景，执行完用户通常
        // 不会立刻看手机确认结果（声音/灯光本身就是反馈），所以不记录
        // SiriActionFeedback——不是漏做，是诚实评估后排除，详见
        // REFACTOR_SUMMARY.md 第三十二轮。
        await send(cmd: "RemoteSearchCar", name: "寻车", notifyOnReturn: false)
    }

    // `notifyOnReturn`：是否在成功/失败后落一份 SiriActionFeedback 标记。
    // 锁车/解锁/开空调/关空调默认 true——这四个指令用户通常想确认"真的生效
    // 了没"；findCar() 显式传 false。不影响上面已有的指令发送/
    // addCommandHistory 逻辑，只是在它们之后再追加一步记录。
    private func send(cmd: String, name: String, temperature: Int = 17,
                       notifyOnReturn: Bool = true) async -> Outcome {
        let store = AppStore.shared
        guard store.isLoggedIn, !store.vehicle.carId.isEmpty else { return .notLoggedIn }
        guard CommandCapability.isSupported(cmd, features: store.vehicle.carFeatures,
                                            isNEV: store.vehicle.isNEV) else {
            return .failed("该车不支持此操作")
        }
        guard await authenticate() else { return .authFailed }
        guard let pin = store.control.readPin(), !pin.isEmpty else { return .noPin }

        let start = Date()
        do {
            _ = try await APIClient.shared.sendControlCommand(cmd: cmd,
                                                             carId: store.vehicle.carId,
                                                             pin: pin,
                                                             temperature: temperature)
            store.control.addCommandHistory(cmd: cmd, name: name, success: true,
                                    duration: Date().timeIntervalSince(start), confirmed: false)
            if notifyOnReturn { SiriActionFeedback.record(name: name, success: true) }
            return .sent
        } catch {
            store.control.addCommandHistory(cmd: cmd, name: name, success: false,
                                    duration: Date().timeIntervalSince(start), confirmed: false)
            if notifyOnReturn { SiriActionFeedback.record(name: name, success: false) }
            return .failed(error.localizedDescription)
        }
    }

    nonisolated static func dialog(_ outcome: Outcome, action: String) -> String {
        switch outcome {
        case .sent: return "已\(action)"
        case .notLoggedIn: return "请先登录并绑定车辆。"
        case .noPin: return "请先在 App 的「我的→设置」里设置控车码。"
        case .authFailed: return "需要先验证 Face ID / 设备密码才能控车。"
        case .failed(let message): return "\(action)失败：\(message)"
        }
    }
}



private func siriResult(_ outcome: SiriCarController.Outcome, action: String) -> some IntentResult & ProvidesDialog {
    let text = SiriCarController.dialog(outcome, action: action)
    return .result(dialog: IntentDialog(LocalizedStringResource(stringLiteral: text)))
}

struct LockCarIntent: AppIntent {
    static var title: LocalizedStringResource = "锁车"
    static var description = IntentDescription("锁定车辆中控锁")
    static var openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult & ProvidesDialog {
        siriResult(await SiriCarController.shared.lock(locked: true), action: "锁车")
    }
}

struct UnlockCarIntent: AppIntent {
    static var title: LocalizedStringResource = "解锁"
    static var description = IntentDescription("解开车辆中控锁")
    static var openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult & ProvidesDialog {
        siriResult(await SiriCarController.shared.lock(locked: false), action: "解锁")
    }
}

struct OpenAirIntent: AppIntent {
    static var title: LocalizedStringResource = "开空调"
    static var description = IntentDescription("打开车内空调（22℃）")
    static var openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult & ProvidesDialog {
        siriResult(await SiriCarController.shared.air(on: true), action: "开空调")
    }
}

struct CloseAirIntent: AppIntent {
    static var title: LocalizedStringResource = "关空调"
    static var description = IntentDescription("关闭车内空调")
    static var openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult & ProvidesDialog {
        siriResult(await SiriCarController.shared.air(on: false), action: "关空调")
    }
}

struct FindCarIntent: AppIntent {
    static var title: LocalizedStringResource = "寻车"
    static var description = IntentDescription("鸣笛并闪灯，帮你找到车")
    static var openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult & ProvidesDialog {
        siriResult(await SiriCarController.shared.findCar(), action: "寻车")
    }
}

struct CarKeeperShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: LockCarIntent(),
                    phrases: ["用\(.applicationName)锁车", "\(.applicationName)锁车"],
                    shortTitle: "锁车",
                    systemImageName: "lock.fill")
        AppShortcut(intent: UnlockCarIntent(),
                    phrases: ["用\(.applicationName)解锁", "\(.applicationName)解锁"],
                    shortTitle: "解锁",
                    systemImageName: "lock.open.fill")
        AppShortcut(intent: OpenAirIntent(),
                    phrases: ["用\(.applicationName)开空调", "\(.applicationName)开空调"],
                    shortTitle: "开空调",
                    systemImageName: "fan.fill")
        AppShortcut(intent: CloseAirIntent(),
                    phrases: ["用\(.applicationName)关空调", "\(.applicationName)关空调"],
                    shortTitle: "关空调",
                    systemImageName: "wind")
        AppShortcut(intent: FindCarIntent(),
                    phrases: ["用\(.applicationName)寻车", "\(.applicationName)寻车"],
                    shortTitle: "寻车",
                    systemImageName: "speaker.wave.2.fill")
    }
}

