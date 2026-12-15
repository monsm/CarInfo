import SwiftUI

// MARK: - Round 3 note
//
// Extracted out of `MapSpineView.swift`'s `quickArm`/`QuickCommand`/
// `refreshCondition` - the bottom bar's "quick vehicle control" menu
// button. This is a real `View` struct (not another `extension
// MapSpineView` in the style of `MapCameraFollow.swift`/`MapNowCard.swift`
// /`MapSpineReadouts.swift`, which read/write `MapSpineView`'s own
// `@State` directly): it takes only `quickRequest` as a `Binding` and
// `barDragging`/`armSize` as plain values, and owns the handful of tiny
// `armDisc`/`armGlyph` helpers itself (duplicated from `MapSpineView`,
// which still needs its own copies for the other bottom-bar buttons -
// each copy is ~5 lines of stateless `View` code, so duplicating them is
// lower-risk here than threading a shared helper across two files
// without a compiler to check the wiring).
struct MapQuickCommandMenu: View {
    @Binding var quickRequest: ControlRequest?
    let barDragging: Bool
    let armSize: CGFloat

    @Environment(AppStore.self) private var store

    struct QuickCommand {
        let key: String
        let name: String
        let symbol: String
        var changesState: Bool = true
    }

    private static let quickCommands: [QuickCommand] = [
        QuickCommand(key: "LockDoor", name: "锁车", symbol: "lock.fill"),
        QuickCommand(key: "UnLockDoor", name: "解锁", symbol: "lock.open.fill"),
        QuickCommand(key: "FlashLight", name: "闪灯", symbol: "lightbulb.fill"),
        QuickCommand(key: "Whistle", name: "鸣笛", symbol: "speaker.wave.2.fill"),
        QuickCommand(key: "RemoteSearchCar", name: "远程寻车", symbol: "location.fill"),
        QuickCommand(key: "UpCarCondition", name: "刷新车况", symbol: "arrow.clockwise",
                     changesState: false)
    ]

    var body: some View {
        if barDragging {
            Color.clear.frame(width: armSize, height: armSize)
        } else {
            Menu {
                ForEach(Self.quickCommands.filter {
                    CommandCapability.isSupported($0.key, features: store.vehicle.carFeatures,
                                                  isNEV: store.vehicle.isNEV)
                }, id: \.key) { c in
                    Button {
                        TokensHaptic.tap()
                        if c.changesState {
                            quickRequest = ControlRequest(key: c.key, name: c.name)
                        } else {
                            Task { await refreshCondition(c) }
                        }
                    } label: {
                        Label(c.name, systemImage: c.symbol)
                    }
                }
            } label: {
                armDisc.overlay { armGlyph(icon: "key.fill") }
            }
            .buttonStyle(.plain)
            .transition(.opacity)
            .accessibilityLabel(Text("快捷车控"))
            .accessibilityHint(Text("锁车、解锁、闪灯、鸣笛、远程寻车（需控车码）、刷新车况"))
        }
    }

    private func refreshCondition(_ c: QuickCommand) async {
        let ok = await store.control.sendControlCommand(c.key, carId: store.vehicle.carId,
                                                         isLoggedIn: store.isLoggedIn)
        ToastManager.shared.show(ok ? "\(c.name)指令已发送" : "\(c.name)发送失败",
                                         icon: ok ? c.symbol : "exclamationmark.triangle.fill")
    }

    private var armDisc: some View {
        Color.clear
            .frame(width: armSize, height: armSize)
            .dsGlass(in: Circle(), tier: .ultraThin, interactive: true)
            .contentShape(Circle())
    }

    private func armGlyph(icon: String) -> some View {
        Image(safeSymbol: icon, fallback: icon)
            .font(TokensTypo.fixed(17, weight: .medium))
            .foregroundStyle(TokensPalette.primary)
            .accessibilityHidden(true)
            .allowsHitTesting(false)
    }
}
