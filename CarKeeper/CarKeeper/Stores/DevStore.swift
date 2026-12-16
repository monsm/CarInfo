import Foundation

@MainActor
final class DevStore {
    func probe(_ title: String, from start: Date, to end: Date) async -> MessageProbe {
        await APIClient.shared.probeMessageWindow(title, from: start, to: end)
    }
}
