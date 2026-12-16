
import SwiftUI
import UIKit

// MARK: - Round 4 note
//
// 这四个"快捷操作"原来每个按钮一碰就直接发车控指令（锁车/鸣笛/闪灯/开空调），
// 零确认 —— 而同一屏顶部的 SOS 按钮反而有"确认拨打"弹窗。锁车、开空调都是会真的
// 作用在车上的动作（空调会耗电、错按锁车可能把人锁在车外），比打一个随时能挂断的
// 电话后果更不可逆，却是这屏里唯一没有二次确认的操作。补一个和 SOS 一样风格的
// confirmationDialog，四个按钮共用同一套。
//
// MARK: - Round 5 arbitration note
//
// 第五轮审计（交互反馈/信息架构/功能缺陷三份报告独立指出同一问题）发现：上面的
// confirmationDialog 只是“要不要发”的二次确认，四个操作本身仍然直接调
// `store.control.sendControlCommand(...)`，完全绕开了 Control 页/地图快捷菜单
// 统一走的 `ControlCommandFlow`（PIN/生物识别验证闸门），而且用 `_ = await ...`
// 丢弃了成功/失败结果、无条件弹"成功"Toast。现在改为设置 `controlRequest`，
// 复用与 ControlView/MapQuickCommandMenu 完全一致的验证与结果反馈路径
// （`ControlCommandFlow` → `CommandCenter.send`，真实成功/失败 Toast 由
// `CommandCenter.finish` 给出）。这顺带修复了"开空调"默认温度被硬编码成
// 接口层默认值 17℃（空调最低档）的问题：现在和 Control 页/场景卡一样，
// 通过 `OpenAir` 自动进入 `ACStepperView` 温度选择步骤（默认 25℃，用户可调）。
enum EmergencyQuickAction: Identifiable {
    case lock, honk, flash, ac
    var id: Self { self }
}

struct EmergencyPanel: View {
    @Environment(AppStore.self) private var store
    @State private var showConfirm = false
    @State private var pendingAction: EmergencyQuickAction?
    @State private var emergencyContact: String = UserDefaults.standard.string(forKey: "emergency_contact") ?? "110"
    @State private var activeEmergency = false
    @State private var controlRequest: ControlRequest?
    // Round 27: 紧急联系人号码是 .phonePad 键盘，没有回车键，之前完全没有办法
    // 从键盘上收起——只能等用户点到屏幕别处。补一个专属的 FocusState，
    // 配合下面键盘工具条的"完成"按钮使用，不影响 emergencyContact 本身的读写。
    @FocusState private var contactFieldFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: TokensSpacing.lg) {
            sosButton

            quickActions

            contactCard

            locationShareCard
        }
        .alert("确认拨打", isPresented: $showConfirm) {
            Button("取消", role: .cancel) {}
            Button("拨打 \(emergencyContact)", role: .destructive) { makeCall() }
        } message: {
            Text("将拨打紧急电话 \(emergencyContact)，是否继续？")
        }
        .confirmationDialog(confirmTitle(pendingAction),
                            isPresented: Binding(get: { pendingAction != nil },
                                                 set: { if !$0 { pendingAction = nil } }),
                            titleVisibility: .visible) {
            if let action = pendingAction {
                Button(confirmTitle(action), role: .destructive) {
                    pendingAction = nil
                    Task { await run(action) }
                }
            }
            Button("取消", role: .cancel) { pendingAction = nil }
        } message: {
            Text("会立即对你的车生效。")
        }
        .overlay(
            Group {
                if activeEmergency {
                    emergencyOverlay
                }
            }
        )
        .controlCommandFlow($controlRequest)
        .accessibilityLabel(Text("紧急求助面板"))
    }

    private var sosButton: some View {
        Button(action: { showConfirm = true }) {
            ZStack {
                Circle()
                    .fill(TokensPalette.error.opacity(0.15))
                    .frame(width: 100, height: 100)
                Circle()
                    .strokeBorder(TokensPalette.error, lineWidth: 3)
                    .frame(width: 100, height: 100)
                    .opacity(activeEmergency ? 0.3 : 1)
                    .animation(TokensMotion.fade, value: activeEmergency)

                VStack(spacing: TokensSpacing.xs) {
                    Image(safeSymbol: "exclamationmark.octagon.fill", fallback: "exclamationmark.octagon.fill")
                        .font(TokensTypo.fixed(28))
                        .foregroundStyle(TokensPalette.error)
                    Text("SOS")
                        .font(TokensTypo.footnote.weight(.bold))
                        .foregroundStyle(TokensPalette.error)
                }
            }
        }
        .accessibilityLabel(Text("紧急呼叫"))
        // Round 7 arbitration: the button is a plain single-tap `Button`
        // (`action: { showConfirm = true }`) with no LongPressGesture
        // anywhere - VoiceOver users double-tap exactly like everywhere
        // else in the app, then meet a confirmation alert. The old hint
        // described a gesture that doesn't exist.
        .accessibilityHint(Text("双击后会出现确认框，确认后拨打紧急电话"))
    }

    // Round 9 redesign: four emergency actions used to sit in a plain
    // `DSGroup` of chevron rows - identical to a settings list, which
    // implies "navigate to a details screen", not "fire this action
    // right now". In a panel whose whole point is fast, unambiguous
    // action under stress, a 2x2 grid of large color-coded tiles (no
    // chevron, no navigation framing) is the right shape - same idiom
    // iOS's own Emergency SOS screen uses.
    private var quickActions: some View {
        VStack(alignment: .leading, spacing: TokensSpacing.sm) {
            DSSectionHeader(title: "快捷操作")
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())],
                      spacing: TokensSpacing.md) {
                emergencyTile(icon: "car.fill", title: "远程锁车", tint: TokensPalette.accent) {
                    pendingAction = .lock
                }
                emergencyTile(icon: "speaker.wave.2.fill", title: "鸣笛", tint: TokensPalette.warning) {
                    pendingAction = .honk
                }
                emergencyTile(icon: "lightbulb.fill", title: "闪灯", tint: TokensPalette.warning) {
                    pendingAction = .flash
                }
                emergencyTile(icon: "snowflake", title: "开空调", tint: TokensPalette.info) {
                    pendingAction = .ac
                }
            }
        }
    }

    private func emergencyTile(icon: String, title: String, tint: Color,
                               action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: TokensSpacing.sm) {
                Image(safeSymbol: icon, fallback: "circle")
                    .font(TokensTypo.fixed(26, weight: .semibold))
                    .foregroundStyle(tint)
                Text(title)
                    .font(TokensTypo.subheadline.weight(.semibold))
                    .foregroundStyle(TokensPalette.primary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, TokensSpacing.lg)
            .background(RoundedRectangle(cornerRadius: TokensRadius.medium, style: .continuous)
                .fill(tint.opacity(0.12)))
            .overlay(RoundedRectangle(cornerRadius: TokensRadius.medium, style: .continuous)
                .strokeBorder(tint.opacity(0.3), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(title))
        .accessibilityAddTraits(.isButton)
    }

    private var contactCard: some View {
        DSGroup(title: "紧急联系人", footer: "SOS 会拨打这个号码。") {
            DSGroupRow {
                HStack(spacing: TokensSpacing.md) {
                    Image(safeSymbol: "person.fill", fallback: "person.fill")
                        .foregroundStyle(TokensPalette.ambient)
                        .accessibilityHidden(true)
                    TextField("输入紧急电话", text: $emergencyContact).accessibilityLabel(Text("紧急联系电话"))
                        .keyboardType(.phonePad)
                        .textContentType(.telephoneNumber)
                        .font(TokensTypo.data)
                        .focused($contactFieldFocused)
                        .toolbar {
                            ToolbarItemGroup(placement: .keyboard) {
                                Spacer()
                                Button("完成") { contactFieldFocused = false }
                            }
                        }
                    Button(action: saveContact) {
                        Image(safeSymbol: "checkmark.circle.fill", fallback: "checkmark.circle.fill")
                            .foregroundStyle(TokensPalette.success)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel(Text("保存联系人"))
                }
            }
        }
    }

    private var locationShareCard: some View {
        DSGroup {
            DSGroupRow {
                DSRow(icon: "location.fill",
                      title: "共享当前位置",
                      subtitle: "发送坐标给紧急联系人",
                      showsChevron: true,
                      action: shareLocation)
            }
        }
    }

    private var emergencyOverlay: some View {
        ZStack {
            TokensPalette.scrim.opacity(0.8).ignoresSafeArea()
            VStack(spacing: 20) {
                Image(safeSymbol: "exclamationmark.octagon.fill", fallback: "exclamationmark.octagon.fill")
                    .font(TokensTypo.fixed(64))
                    .foregroundStyle(TokensPalette.error)
                    .accessibilityHidden(true)

                Text("紧急呼叫中...")
                    .font(TokensTypo.title.bold())
                    .foregroundStyle(TokensPalette.labelOnTint)

                Text("正在联系 \(emergencyContact)")
                    .font(TokensTypo.subheadline)
                    .foregroundStyle(TokensPalette.secondary)

                Button(action: cancelEmergency) {
                    Text("取消")
                        .font(TokensTypo.headline)
                        .foregroundStyle(TokensPalette.labelOnTint)
                        .padding(.horizontal, TokensSpacing.xl)
                        .padding(.vertical, TokensSpacing.snug)
                        // Round 38: `TokensPalette.track` is this app's
                        // "disabled/inert" token elsewhere (ACStepperView's
                        // unusable +/- buttons, PINKeypadView's empty dot
                        // outline) - here it was reused for the one
                        // interactive element on a full-screen "emergency
                        // call in progress" overlay, which undersells the
                        // urgency of the only thing a user can tap.
                        .background(Capsule().strokeBorder(TokensPalette.labelOnTint.opacity(0.6),
                                                           lineWidth: 1.4))
                }
            }
        }
    }

    private func makeCall() {
        activeEmergency = true
        showConfirm = false
        if let url = URL(string: "tel://\(emergencyContact)"), UIApplication.shared.canOpenURL(url) {
            UIApplication.shared.open(url)
        }
    }

    private func cancelEmergency() {
        activeEmergency = false
    }

    private func confirmTitle(_ action: EmergencyQuickAction?) -> String {
        switch action {
        case .lock: return "远程锁车"
        case .honk: return "鸣笛"
        case .flash: return "闪灯"
        case .ac: return "开空调"
        case nil: return ""
        }
    }

    private func run(_ action: EmergencyQuickAction) async {
        switch action {
        case .lock: await lockCar()
        case .honk: await honkCar()
        case .flash: await flashLights()
        case .ac: await turnOnAC()
        }
    }

    private func lockCar() async {
        controlRequest = ControlRequest(key: "LockDoor", name: "远程锁车")
    }

    private func honkCar() async {
        controlRequest = ControlRequest(key: "Whistle", name: "鸣笛")
    }

    private func flashLights() async {
        controlRequest = ControlRequest(key: "FlashLight", name: "闪灯")
    }

    private func turnOnAC() async {
        controlRequest = ControlRequest(key: "OpenAir", name: "开空调")
    }

    private func saveContact() {
        UserDefaults.standard.set(emergencyContact, forKey: "emergency_contact")
        ToastManager.shared.show("联系人已保存", icon: "checkmark.circle.fill")
    }

    private func shareLocation() {
        guard let loc = store.location.currentLocation else {
            ToastManager.shared.show("暂无位置数据", icon: "location.slash")
            return
        }
        let text = "我的位置：\(loc.coordinate.latitude), \(loc.coordinate.longitude)"
        let vc = UIActivityViewController(activityItems: [text], applicationActivities: nil)
        if let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene {
            scene.windows.first?.rootViewController?.present(vc, animated: true)
        }
    }
}

struct EmergencyPanel_Previews: PreviewProvider {
    static var previews: some View {
        EmergencyPanelPreview()
    }
}

private struct EmergencyPanelPreview: View {
    var body: some View {
        NavigationStack {
            EmergencyPanel()
        }
        .environment(AppStore.shared)
    }
}
