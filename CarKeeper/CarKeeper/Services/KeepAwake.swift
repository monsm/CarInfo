import Combine
import UIKit


@MainActor
final class KeepAwake {

    static let shared = KeepAwake()

    private init() {}

    private var applied: Bool? = nil
    private var started = false
    private var chargingSink: AnyCancellable?

    func start() {
        guard !started else { return }
        started = true
        chargingSink = ChargingStatusMonitor.shared.$isCharging
            .sink { [weak self] _ in
                Task { @MainActor in self?.apply() }
            }
        apply()
        arm()
    }

    func stop() {
        chargingSink?.cancel()
        chargingSink = nil
        started = false
        applied = nil
        UIApplication.shared.isIdleTimerDisabled = false
    }

    private func arm() {
        guard started else { return }
        withObservationTracking {
            _ = AppStore.shared.location.isCarMoving
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, self.started else { return }
                self.apply()
                self.arm()
            }
        }
    }

    private func apply() {
        let moving = AppStore.shared.location.isCarMoving
        let charging = ChargingStatusMonitor.shared.isCharging
        let keepOn = moving || charging
        guard applied != keepOn else { return }
        applied = keepOn
        UIApplication.shared.isIdleTimerDisabled = keepOn
    }
}
