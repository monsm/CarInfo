import UserNotifications
import UIKit

final class NotificationPresenter: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationPresenter()

    private override init() { super.init() }

    func install() {
        UNUserNotificationCenter.current().delegate = self
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completionHandler:
                                @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }
}

// MARK: - Round 35 relocation
//
// ToastManager used to live at the bottom of AppStore.swift even though it
// has no relationship to that file's job of coordinating the sub-stores
// (login state / cache invalidation / car selection). It is moved here
// verbatim - same type name, same `.shared` singleton, same method
// signature - so every existing `ToastManager.shared.show(...)` call site
// keeps compiling unchanged. This file is where it belongs: a UI-adjacent
// notification/feedback presenter.
@MainActor
final class ToastManager: ObservableObject {
    static let shared = ToastManager()

    @Published var currentItem: (text: String, icon: String)? = nil

    private var dismissHandle: DispatchWorkItem?

    private init() {}

    func show(_ text: String, icon: String = "checkmark.circle.fill", duration: Double = 1.8) {
        dismissHandle?.cancel()
        currentItem = (text, icon)
        // Round 7 arbitration: every one of this app's "锁车已完成/失败"
        // "电量低于20%" "数据已清除" style confirmations went through this
        // one spot, and none of them were ever announced to VoiceOver -
        // the toast is a purely visual fade-in in a screen corner the
        // focus never moves to. This is the single fix point for all of
        // them at once.
        UIAccessibility.post(notification: .announcement, argument: text)
        let work = DispatchWorkItem { [weak self] in self?.currentItem = nil }
        dismissHandle = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }
}
