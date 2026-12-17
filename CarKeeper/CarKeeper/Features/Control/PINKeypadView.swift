import Combine
import SwiftUI
import UIKit


struct PINKeypadView: View {
    // Round 5 arbitration: `mode` 区分“确认已有 PIN 以发指令”（默认，会校验）
    // 和“设置/修改 PIN”（我的→设置 的入口会用这个）。
    //
    // Round 7 arbitration: `.setup` 原来完全跳过校验——已有旧 PIN 时既不要求
    // 验证旧 PIN、也不触发生物识别，输入 6 位新 PIN 就直接覆盖旧值，且没有
    // “再输入一次”确认步骤。控车码是整条 ControlCommandFlow 用来防止“别人
    // 拿到手机就能遥控车辆”的唯一凭证，但修改这个凭证本身却不需要任何验证
    // ——只要手机解锁状态下被他人短暂拿到，就能在“我的”里悄悄把控车码改成
    // 自己知道的值。现在 `.setup` 内部多了一个状态机：若已存在旧 PIN，先要求
    // 验证旧 PIN（verifyOld）；然后输入新 PIN（enterNew）；再输入一次确认
    // （confirmNew），两次一致才真正保存并 post `.pinConfirmed`。
    enum Mode { case confirm, setup }
    var mode: Mode = .confirm
    // Round 7 arbitration: `ControlCommandFlow` 的 pin/temp 两个 sheet 取消时
    // 不会清空 `pending`/`request`，与 biometric 分支显式三连清空不一致（见
    // ControlCommandFlow.swift 的注释）。让“取消”按钮显式回调而不是仅仅依赖
    // sheet dismiss 的隐式路径，才能让调用方在真正取消时做清理，而不会在
    // “成功流程里途经的 dismiss”上误清理。
    var onCancel: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    // Round 38: this file was the one interactive feedback animation in
    // the app with no Reduce Motion branch at all - and the strongest
    // one (3x repeat at 6x speed), on a security-relevant screen.
    // ACStepperView/DSSwipeStrip/MapWallpaperLayer all already branch on
    // this same environment value.
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pin = ""
    @State private var wrongPin = false
    @State private var setupStage: SetupStage = .enterNew
    @State private var firstEntry = ""
    @State private var confirmToken = 0
    @State private var lockRemaining = 0
    private let keys = ["1","2","3","4","5","6","7","8","9","","0","del"]

    private enum SetupStage { case verifyOld, enterNew, confirmNew }

    var body: some View {
        VStack(spacing: TokensSpacing.lg) {
            Capsule().fill(TokensPalette.secondary.opacity(0.4)).frame(width: 40, height: 5)
            VStack(spacing: TokensSpacing.xs) {
                Text(titleText).font(TokensTypo.title)
                Text(subtitleText)
                    .font(TokensTypo.caption)
                    .foregroundStyle(wrongPin ? TokensPalette.error : TokensPalette.secondary)
            }
            // Round 9 redesign: the 6-position PIN indicator used to be a
            // row of square text boxes that briefly echoed the typed
            // digit - a form entry field shape, not a security control.
            // Switched to filled/outline dots (the iOS Passcode idiom) so
            // entered digits are never shown, with a shake on `wrongPin`.
            // The keypad itself moved from rounded-rect "form buttons" to
            // circular keys, the shape every native numeric keypad uses,
            // so this reads as a secure PIN pad rather than a text form.
            HStack(spacing: TokensSpacing.md) {
                ForEach(0..<6, id: \.self) { i in
                    Circle()
                        .fill(i < pin.count
                              ? (wrongPin ? TokensPalette.error : TokensPalette.ambient)
                              : Color.clear)
                        .frame(width: 14, height: 14)
                        .overlay(Circle().strokeBorder(wrongPin ? TokensPalette.error : TokensPalette.track,
                                                       lineWidth: 1.4))
                        .scaleEffect(i < pin.count ? 1 : 0.9)
                        .animation(TokensMotion.tap, value: pin.count)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("已输入 \(pin.count) 位，共 6 位"))
            .offset(x: wrongPin ? 6 : 0)
            .animation(
                reduceMotion
                    ? .easeInOut(duration: 0.15)
                    : (wrongPin ? .default.repeatCount(3).speed(6) : .default),
                value: wrongPin
            )
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()),
                                GridItem(.flexible())],
                      spacing: TokensSpacing.lg) {
                ForEach(keys, id: \.self) { k in
                    if k.isEmpty {
                        // Round 7 arbitration: this is a pure layout
                        // placeholder (9-grid's 10th slot) - it used to be
                        // wrapped in a real, focusable `Button` with an
                        // empty accessibility label, so VoiceOver users
                        // swiping from "7/8/9" to "0" stopped on a dead,
                        // silent stop. A plain hidden view removes it from
                        // the accessibility tree entirely.
                        Color.clear
                            .frame(maxWidth: .infinity, minHeight: 72)
                            .accessibilityHidden(true)
                    } else {
                        Button {
                            onKey(k)
                        } label: {
                            Group {
                                if k == "del" { Image(safeSymbol: "delete.left", fallback: "delete.left") }
                                else { Text(k) }
                            }
                            .font(TokensTypo.metric(24))
                            .frame(width: 72, height: 72)
                            .background(Circle().fill(TokensPalette.fillSubtle))
                            .foregroundStyle(TokensPalette.primary)
                            .frame(maxWidth: .infinity, minHeight: 72)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text(k == "del" ? "删除" : k))
                    }
                }
            }
            .disabled(lockRemaining > 0)
            Button("取消") {
                onCancel?()
                dismiss()
            }
                .font(TokensTypo.headline)
                .foregroundStyle(TokensPalette.secondary)
                .padding(.bottom, TokensSpacing.sm)
        }
        .padding(TokensSpacing.xxl)
        .presentationDetents([.large])
        .presentationDragIndicator(.hidden)
        .onAppear {
            setupStage = (mode == .setup && AppStore.shared.control.readPin() != nil)
                ? .verifyOld : .enterNew
            lockRemaining = PinStore.lockSecondsRemaining()
        }
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { _ in
            if lockRemaining > 0 {
                lockRemaining = PinStore.lockSecondsRemaining()
            }
        }
        .onDisappear {
            confirmToken += 1
        }
    }

    private var titleText: String {
        switch (mode, setupStage) {
        case (.confirm, _): return "输入控车码"
        case (.setup, .verifyOld): return "验证原控车码"
        case (.setup, .enterNew): return "设置新控车码"
        case (.setup, .confirmNew): return "再输一次确认"
        }
    }

    private var subtitleText: String {
        if lockRemaining > 0 {
            return "尝试次数过多，请 \(lockRemaining) 秒后再试"
        }
        if wrongPin {
            return "控车码不正确，请重新输入"
        }
        switch (mode, setupStage) {
        case (.confirm, _): return "6 位数字，输满自动执行"
        case (.setup, .verifyOld): return "先验证当前控车码，再设置新的"
        case (.setup, .enterNew): return "输入 6 位新控车码"
        case (.setup, .confirmNew): return "请再输入一次刚才的新控车码"
        }
    }

    private func onKey(_ k: String) {
        guard lockRemaining == 0 else {
            return
        }
        if wrongPin { wrongPin = false }
        if k == "del" { if !pin.isEmpty { pin.removeLast() } }
        else if !k.isEmpty { pin = String((pin + k).prefix(6)) }
        if pin.count == 6 {
            confirmToken += 1
            let token = confirmToken
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                guard token == confirmToken else {
                    return
                }
                confirm()
            }
        }
    }

    private func fail() {
        TokensHaptic.result(false)
        withAnimation(TokensMotion.tap) { wrongPin = true }
        pin = ""
        let lockSeconds = PinStore.recordFailure()
        if lockSeconds > 0 {
            lockRemaining = lockSeconds
            announce("尝试次数过多，请稍后再试")
        } else {
            announce("控车码不正确，请重新输入")
        }
    }

    private func announce(_ text: String) {
        UIAccessibility.post(notification: .announcement, argument: text)
    }

    private func confirm() {
        guard pin.count == 6 else { return }
        switch mode {
        case .confirm:
            if let saved = AppStore.shared.control.readPin(), saved != pin {
                fail()
                return
            }
            PinStore.clearFailures()
            NotificationCenter.default.post(name: .pinConfirmed, object: pin)
            dismiss()
        case .setup:
            switch setupStage {
            case .verifyOld:
                guard let saved = AppStore.shared.control.readPin(), saved == pin else {
                    fail()
                    return
                }
                PinStore.clearFailures()
                pin = ""
                setupStage = .enterNew
                announce(titleText)
            case .enterNew:
                firstEntry = pin
                pin = ""
                setupStage = .confirmNew
                announce(titleText)
            case .confirmNew:
                guard firstEntry == pin else {
                    fail()
                    firstEntry = ""
                    setupStage = .enterNew
                    return
                }
                PinStore.clearFailures()
                NotificationCenter.default.post(name: .pinConfirmed, object: pin)
                dismiss()
            }
        }
    }
}
