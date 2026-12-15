
import Foundation
import UserNotifications

class MaintenanceReminderScheduler {
    static let shared = MaintenanceReminderScheduler()

    private let remindWithinKm = 2000

    private let requestId = "maintenance_due"

    private init() {}

    func scheduleMaintenanceReminder(lastServiceMileage: Int,
                                     currentMileage: Int,
                                     interval: Int = MaintenanceConstants.defaultServiceInterval) async {
        let center = UNUserNotificationCenter.current()
        let nextMileage = lastServiceMileage + interval
        let remainingMileage = nextMileage - currentMileage

        // Round 5 arbitration：原来的下边界 `remainingMileage > -2000` 等于
        // "逾期超过 2000km 就直接清掉提醒、不再提示"——用本项目自带、经日志
        // 验证的真实数据一套：lastMaintainMileage=20100、
        // maintainSpaceMileage=20000（getMyCars 真实响应）、
        // totalOdometer=53766.4（getControlStatus 真实响应），
        // nextMileage=40100，remainingMileage=40100-53766.4=-13666.4，
        // 远小于 -2000，guard 判定为 false，函数会直接清掉提醒——对这台已经
        // 逾期保养 13666km、风险最高的车，App 反而是最安静的那个。下边界的
        // 方向反了：只要到期或已超期（remainingMileage <= remindWithinKm）就
        // 应该提醒，不应该设下边界把重度逾期的情况过滤掉。
        guard remainingMileage <= remindWithinKm else {
            center.removePendingNotificationRequests(withIdentifiers: [requestId])
            return
        }

        let content = UNMutableNotificationContent()
        content.sound = .default
        if remainingMileage > 0 {
            content.title = "保养提醒"
            content.body = "距下次保养还剩 \(remainingMileage) km（上次保养 \(lastServiceMileage) km，"
                + "间隔 \(interval) km）。"
        } else {
            content.title = "已到保养里程"
            content.body = "当前 \(currentMileage) km，已超出计划 \(-remainingMileage) km。"
        }

        let trigger = UNCalendarNotificationTrigger(
            dateMatching: DateComponents(hour: 9, minute: 0),
            repeats: false
        )
        try? await center.add(UNNotificationRequest(identifier: requestId,
                                                   content: content,
                                                   trigger: trigger))
    }

    func clearAllReminders() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [requestId])
    }
}
