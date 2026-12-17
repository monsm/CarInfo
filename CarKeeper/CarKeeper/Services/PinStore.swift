import Foundation
import Security

enum PinStore {
    private static let service = "com.carkeeper.pin"
    private static let account = "car_pin"
    private static let failKey = "carkeeper_pin_fail_count"
    private static let lockKey = "carkeeper_pin_lock_until"
    private static let maxAttempts = 5
    private static let baseLockSeconds = 30
    private static let maxLockSeconds = 300

    private static func query() -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    static func save(_ pin: String) {
        guard let data = pin.data(using: .utf8) else { return }
        let base = query()
        let attrs: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        let updated = SecItemUpdate(base as CFDictionary, attrs as CFDictionary)
        if updated == errSecItemNotFound {
            var add = base
            add.merge(attrs) { _, new in new }
            SecItemAdd(add as CFDictionary, nil)
        }
    }

    static func read() -> String? {
        var q = query()
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = 1
        var result: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func delete() {
        SecItemDelete(query() as CFDictionary)
    }

    static var failedAttempts: Int {
        get { UserDefaults.standard.integer(forKey: failKey) }
        set { UserDefaults.standard.set(newValue, forKey: failKey) }
    }

    static func lockSecondsRemaining(now: Date = Date()) -> Int {
        let until = UserDefaults.standard.double(forKey: lockKey)
        guard until > 0 else {
            return 0
        }
        return max(0, Int(until - now.timeIntervalSince1970))
    }

    @discardableResult
    static func recordFailure(now: Date = Date()) -> Int {
        let until = UserDefaults.standard.double(forKey: lockKey)
        if until > 0, until <= now.timeIntervalSince1970 {
            failedAttempts = 0
        }
        let next = failedAttempts + 1
        failedAttempts = next
        guard next >= maxAttempts else {
            return 0
        }
        let over = next - maxAttempts
        let seconds = min(baseLockSeconds << min(over, 4), maxLockSeconds)
        UserDefaults.standard.set(now.timeIntervalSince1970 + Double(seconds), forKey: lockKey)
        return seconds
    }

    static func clearFailures() {
        failedAttempts = 0
        UserDefaults.standard.removeObject(forKey: lockKey)
    }
}
