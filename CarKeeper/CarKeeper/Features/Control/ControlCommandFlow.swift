import SwiftUI

// 指令 → funCode 能力位的唯一映射。门控不能只做在列表层：3D 车模点击、
// 地图快捷菜单、紧急面板、Siri 都有独立入口。放在发令前一公里处统一裁决，
// 与列表隐藏用的是同一份 capability 语义。
enum CommandCapability {
    static func key(for cmd: String, isNEV: Bool) -> String? {
        switch cmd {
        case "LockDoor", "UnLockDoor": return "doorBtn"
        case "FlashLight": return "lightBtn"
        case "UpCarCondition": return "statusBtn"
        case "OpenAir", "CloseAir": return isNEV ? "bbAirBtn" : "airBtn"
        default: return nil
        }
    }

    static func isSupported(_ cmd: String, features: CarFeatures?, isNEV: Bool) -> Bool {
        guard let key = key(for: cmd, isNEV: isNEV) else { return true }
        return features?.capability(key, isNEV: isNEV) ?? true
    }
}

struct ControlRequest: Equatable {
    let uid = UUID()
    let key: String
    let name: String
    var temp: Int? = nil
    // Round 7 arbitration: preset scenes (ControlScenesCard) already carry
    // a fixed temperature and their footer promises "每个场景一条指令，
    // 先验身再发" - but `start()` used to force every `OpenAir` request
    // through the ACStepperView confirm step regardless, contradicting
    // that "one command" framing with an undocumented extra step. True
    // only for requests whose temp was already decided by the caller.
    var skipTempConfirm: Bool = false
}

private enum ControlStage: Equatable {
    case none
    case temp
    case biometric
    case pin
}

struct ControlCommandFlow: ViewModifier {
    @Binding var request: ControlRequest?

    @Environment(AppStore.self) private var store
    @ObservedObject private var commands = CommandCenter.shared

    @State private var temp = 25
    @State private var pending: ControlRequest?
    @State private var stage: ControlStage = .none
    @State private var isAuthed = false

    func body(content: Content) -> some View {
        content
            .onChange(of: request) { _, r in
                guard let r else { return }
                start(r)
            }
            .sheet(isPresented: stageBinding(.temp)) {
                // Round 7 arbitration: explicit onCancel so the "取消"
                // button in ACStepperView actually clears `pending`/
                // `request` like the biometric overlay's onCancel already
                // does - previously only the sheet's own isPresented
                // binding fired (`stage = .none`), leaving a stale
                // `pending`/`request` behind after the user cancels.
                ACStepperView(initialTemp: $temp, onCancel: { pending = nil; request = nil })
                    .onReceive(NotificationCenter.default.publisher(for: .tempConfirmed)) { note in
                        if let t = note.object as? Int { temp = t }
                        stage = .none
                        gate()
                    }
            }
            .sheet(isPresented: stageBinding(.pin)) {
                // Round 7 arbitration: same fix as the .temp sheet above -
                // PINKeypadView's own "取消" now calls this explicitly.
                PINKeypadView(onCancel: { pending = nil; request = nil })
                    .onReceive(NotificationCenter.default.publisher(for: .pinConfirmed)) { note in
                        guard let pin = note.object as? String else { return }
                        stage = .none
                        if store.control.readPin() == nil {
                            store.control.savePin(pin)
                            ToastManager.shared.show("PIN码已安全保存", icon: "key.fill")
                        }
                        fire(pin: pin)
                    }
            }
            .overlay {
                if stage == .biometric {
                    // Round 5 arbitration: 原来生物识别成功后仍会把 stage 切到 .pin，
                    // 强迫用户再手动输一遍 6 位 PIN——等于 Face ID 只是加了一道门槛，
                    // 对用户没有任何"免输入"的好处，是这条分支从未被启用也没人发现的
                    // 原因之一。现在改为：验证成功且本机已存过 PIN 时，直接用已保存的
                    // PIN 发指令（真正替代手动输入）；没有保存过 PIN（极端情况，理论上
                    // 不会发生，因为 hasBiometricSetup 只会在已存过 PIN 后才可能被打开）
                    // 时才回退到 PIN 键盘首次录入。同时补上"取消"按钮，和 PIN/温度两步
                    // 保持同等的可退出性。
                    BiometricLockOverlay(isAuthenticated: $isAuthed, onCancel: {
                        stage = .none
                        pending = nil
                        request = nil
                    })
                        .onAppear { isAuthed = false }
                        .onChange(of: isAuthed) { _, ok in
                            guard ok else { return }
                            if let saved = store.control.readPin() {
                                stage = .none
                                fire(pin: saved)
                            } else {
                                stage = .pin
                            }
                        }
                }
            }
    }

    private func stageBinding(_ s: ControlStage) -> Binding<Bool> {
        Binding(get: { stage == s },
                set: { if !$0 && stage == s { stage = .none } })
    }


    private func start(_ r: ControlRequest) {
        guard !commands.busy, commands.running == nil else { return }
        guard !store.vehicle.carId.isEmpty else {
            ToastManager.shared.show("请先选择车辆", icon: "car.fill")
            return
        }
        guard CommandCapability.isSupported(r.key, features: store.vehicle.carFeatures,
                                            isNEV: store.vehicle.isNEV) else {
            ToastManager.shared.show("该车不支持此操作", icon: "lock.slash")
            request = nil
            return
        }
        pending = r
        if let t = r.temp { temp = t }
        if r.key == "OpenAir" && !r.skipTempConfirm { stage = .temp } else { gate() }
    }

    private func gate() {
        if store.control.canUseBiometric() && store.control.hasBiometricSetup {
            stage = .biometric
        } else {
            stage = .pin
        }
    }

    private func fire(pin: String) {
        guard let p = pending else { return }
        commands.send(cmd: p.key,
                      temperature: p.key == "OpenAir" ? temp : 17,
                      pin: pin,
                      displayName: p.name)
        pending = nil
        request = nil
    }
}

extension View {
    func controlCommandFlow(_ request: Binding<ControlRequest?>) -> some View {
        modifier(ControlCommandFlow(request: request))
    }
}
