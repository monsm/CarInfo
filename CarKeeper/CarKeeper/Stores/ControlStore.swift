import Foundation
import Observation
import LocalAuthentication

// MARK: - Round 3 note — see VehicleStore.swift for the split rationale.
//
// `ControlStore` owns everything about sending commands to the car and
// gating that with a PIN/biometric: the raw "control" response cache, the
// command-run history list, `sendControlCommand`, and the PIN/biometric
// helpers that used to be plain `AppStore` methods. `sendControlCommand`
// now takes `carId`/`isLoggedIn` as parameters instead of reading
// `AppStore.carId`/`AppStore.isLoggedIn` through a back-reference - every
// call site (EmergencyPanel.swift, MapSpineView.swift) was updated to pass
// `store.vehicle.carId` / `store.isLoggedIn` explicitly. This keeps this
// store with zero dependency on its siblings, matching VehicleStore's
// `maintenancePlan(control:)` approach.
@MainActor
@Observable
final class ControlStore {

    /// Raw "control" response (`getControlStatus`, see `CAControlStatus`
    /// in NetworkContracts.swift). Written by `AppStore.saveCache(_:)`.
    /// This is also what used to be `AppStore.controlCache`.
    var cache: [String: Any]? = nil

    /// Command-run history (locks, AC, flash, etc.), capped at 50 - same
    /// `CommandHistoryTracker.insert` logic as before.
    var commandHistory: [AppStore.HistoryEntry] = []

    func addCommandHistory(cmd: String, name: String, success: Bool,
                           duration: TimeInterval, confirmed: Bool = true) {
        let entry = AppStore.HistoryEntry(cmd: cmd, name: name,
                                          startedAt: Date().advanced(by: -duration),
                                          finishedAt: Date(), success: success,
                                          confirmed: confirmed, duration: duration)
        commandHistory = CommandHistoryTracker.insert(entry, into: commandHistory)
    }

    /// Identical body to the old `AppStore.sendControlCommand(_:)`, just
    /// with `carId`/`isLoggedIn` as parameters instead of reading them off
    /// `self` (there is no `self.carId` on this store - vehicle identity
    /// lives on `VehicleStore`).
    func sendControlCommand(_ cmd: String, carId: String, isLoggedIn: Bool) async -> Bool {
        guard isLoggedIn, !carId.isEmpty else { return false }
        let pin = readPin() ?? ""
        do {
            _ = try await CommandService.submit(cmd: cmd, carId: carId, pin: pin)
            let sessionStillValid = isLoggedIn && carId == AppStore.shared.vehicle.carId
            if !sessionStillValid {
                return false
            }
            // Round 5 arbitration：这里只确认了"HTTP 请求没有抛错"（即指令已被
            // 服务端受理），并没有像 CommandCenter.send 那样轮询
            // getControlInfo 的 HandleStatus/CmdFinishTime 来确认车端真实执行
            // 结果——两者写入的是同一张 commandHistory 列表，"执行记录"卡片的
            // 成功率统计口径正是 `success && confirmed`。之前默认
            // `confirmed: true` 会把"服务端已受理"直接当成"车端已confirmed
            // 执行成功"写入历史，误导成功率展示。改为显式传 false：忠实记录
            // "已提交但未确认车端执行结果"，不伪造确认状态。
            addCommandHistory(cmd: cmd, name: cmd, success: true, duration: 0, confirmed: false)
            return true
        } catch {
            addCommandHistory(cmd: cmd, name: cmd, success: false, duration: 0,
                              confirmed: false)
            return false
        }
    }

    // MARK: - PIN & biometric auth (moved verbatim from AppStore.swift)

    private static let biometricSetupKey = "carkeeper_biometric_setup"

    func savePin(_ pin: String) { PinStore.save(pin) }

    func readPin() -> String? { PinStore.read() }

    func deletePin() { PinStore.delete() }

    var hasBiometricSetup: Bool {
        get { UserDefaults.standard.bool(forKey: Self.biometricSetupKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.biometricSetupKey) }
    }

    func canUseBiometric() -> Bool {
        let context = LAContext()
        var error: NSError?
        return context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
    }

    func authenticateWithBiometrics(reason: String) async -> Bool {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) else {
            return false
        }
        do {
            try await context.evaluatePolicy(
                .deviceOwnerAuthenticationWithBiometrics,
                localizedReason: reason
            )
            return true
        } catch {
            return false
        }
    }
}
