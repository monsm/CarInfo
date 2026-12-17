
import Foundation
import UserNotifications

@MainActor
final class ChargingStatusMonitor: ObservableObject {
    static let shared = ChargingStatusMonitor()
    private init() {}


    @Published private(set) var isCharging = false
    @Published private(set) var soc = 0
    @Published private(set) var powerKW: Double = 0

    @Published private(set) var sessionStartSOC: Int?
    @Published private(set) var sessionStartAt: Date?

    @Published private(set) var lastEvent: String?
    @Published private(set) var lastEventAt: Date?

    private(set) var completedSessions = 0


    private var lastCharging: Bool?
    private var notifiedFullSOC = -1

    private static let sessionActiveKey = "carkeeper_charge_session_active"
    private static let sessionSocKey = "carkeeper_charge_session_soc"
    private static let sessionAtKey = "carkeeper_charge_session_at"

    private func persistSession(active: Bool) {
        let defaults = UserDefaults.standard
        defaults.set(active, forKey: Self.sessionActiveKey)
        defaults.set(sessionStartSOC ?? -1, forKey: Self.sessionSocKey)
        defaults.set(sessionStartAt?.timeIntervalSince1970 ?? 0, forKey: Self.sessionAtKey)
    }


    func startMonitoring() {
        lastCharging = nil
        notifiedFullSOC = -1
        if UserDefaults.standard.bool(forKey: Self.sessionActiveKey) {
            let storedSOC = UserDefaults.standard.integer(forKey: Self.sessionSocKey)
            if storedSOC >= 0 { self.sessionStartSOC = storedSOC }
            let startedAt = UserDefaults.standard.double(forKey: Self.sessionAtKey)
            if startedAt > 0 { self.sessionStartAt = Date(timeIntervalSince1970: startedAt) }
        }
    }

    func stopMonitoring() {
        lastCharging = nil
    }

    func reset() {
        isCharging = false
        soc = 0
        powerKW = 0
        sessionStartSOC = nil
        sessionStartAt = nil
        lastEvent = nil
        lastEventAt = nil
        completedSessions = 0
        lastCharging = nil
        notifiedFullSOC = -1
        UserDefaults.standard.removeObject(forKey: Self.sessionActiveKey)
        UserDefaults.standard.removeObject(forKey: Self.sessionSocKey)
        UserDefaults.standard.removeObject(forKey: Self.sessionAtKey)
    }

    @discardableResult
    func requestAuthorization() async -> Bool {
        let center = UNUserNotificationCenter.current()
        let status = await center.notificationSettings().authorizationStatus
        guard status == .notDetermined else { return status == .authorized }
        return (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
    }


    private func socText(_ soc: Int) -> String {
        soc >= 0 ? "\(soc)%" : "电量未上报"
    }

    func observe(soc: Int, charging: Bool, powerKW: Double?) {
        self.isCharging = charging
        self.soc = soc
        self.powerKW = powerKW ?? 0

        guard let previous = lastCharging else {
            lastCharging = charging
            if charging {
                if sessionStartSOC == nil {
                    sessionStartSOC = soc >= 0 ? soc : nil
                    sessionStartAt = Date()
                    mark("已连接到充电桩（中途启动）")
                } else {
                    mark("充电中（恢复前台）")
                }
                persistSession(active: true)
            } else if UserDefaults.standard.bool(forKey: Self.sessionActiveKey) {
                let gained = sessionStartSOC.map { soc - $0 }
                completedSessions += 1
                var body = "当前\(socText(soc))"
                if let gain = gained, gain > 0 { body += "，离开前台期间充进去 \(gain)%" }
                mark("充电结束（恢复前台时补发）· \(body)")
                notify(title: "充电结束", body: body + "。")
                sessionStartSOC = nil
                sessionStartAt = nil
                notifiedFullSOC = -1
                persistSession(active: false)
            }
            return
        }

        guard previous != charging else {
            if charging && soc >= 100 && notifiedFullSOC != soc {
                notifiedFullSOC = soc
                mark("电量已满（\(socText(soc))）")
                notify(title: "充电完成",
                       body: "电量已达 \(socText(soc))，可以拔枪了。")
            }
            return
        }

        lastCharging = charging
        if charging {
            sessionStartSOC = soc >= 0 ? soc : nil
            sessionStartAt = Date()
            mark("开始充电 · 起始 \(soc)%")
            notify(title: "已开始充电",
                   body: "当前\(socText(soc))\(powerKW.map { String(format: " · %.1f kW", $0) } ?? "")。")
            persistSession(active: true)
        } else {
            let gained = sessionStartSOC.map { soc - $0 }
            completedSessions += 1
            var body = "当前电量 \(soc)%"
            if let gain = gained, gain > 0 { body += "，这次充进去 \(gain)%" }
            mark("充电结束 · \(body)")
            notify(title: "充电结束", body: body + "。")
            sessionStartSOC = nil
            sessionStartAt = nil
            notifiedFullSOC = -1
            persistSession(active: false)
        }
    }


    private func mark(_ text: String) {
        lastEvent = text
        lastEventAt = Date()
    }

    private func notify(title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(identifier: "charge_\(UUID().uuidString)",
                                           content: content,
                                           trigger: nil)
        Task {
            try? await UNUserNotificationCenter.current().add(request)
        }
    }

    var summary: String {
        if isCharging {
            let from = sessionStartSOC.map { "\($0)% → " } ?? ""
            return "充电中 · \(from)\(socText(soc))\(powerKW > 0 ? String(format: " · %.1f kW", powerKW) : "")"
        }
        return lastEvent ?? "未充电"
    }
}
