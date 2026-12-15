import Foundation

struct FlexObject {
    private let raw: [String: Any]

    init(_ raw: [String: Any]) {
        self.raw = raw
    }

    init(_ raw: [String: Any]?) {
        self.raw = raw ?? [:]
    }

    var isEmpty: Bool { raw.isEmpty }

    subscript(key: String) -> Any? {
        if let value = raw[key], !(value is NSNull) {
            return value
        }
        let lowered = key.lowercased()
        var candidates: [(String, Any)] = []
        for (candidate, value) in raw where candidate.lowercased() == lowered {
            if !(value is NSNull) {
                candidates.append((candidate, value))
            }
        }
        candidates.sort { $0.0 < $1.0 }
        if let first = candidates.first {
            return first.1
        }
        return nil
    }

    func string(_ names: String...) -> String? {
        firstValue(names).flatMap(FlexObject.flexString)
    }

    func number(_ names: String...) -> Double? {
        firstValue(names).flatMap(FlexObject.flexNumber)
    }

    func int(_ names: String...) -> Int? {
        firstValue(names).flatMap(FlexObject.flexInt)
    }

    func bool(_ names: String...) -> Bool? {
        firstValue(names).flatMap(FlexObject.flexBool)
    }

    func array(_ names: String...) -> [FlexObject] {
        guard let found = firstValue(names) else {
            return []
        }
        if let arr = found as? [Any] {
            return arr.compactMap { item -> FlexObject? in
                guard let dict = item as? [String: Any] else {
                    return nil
                }
                return FlexObject(dict)
            }
        }
        return []
    }

    func object(_ names: String...) -> FlexObject? {
        guard let dict = firstValue(names) as? [String: Any] else {
            return nil
        }
        return FlexObject(dict)
    }

    func any(_ names: String...) -> Any? {
        firstValue(names)
    }

    func doubleArray(_ names: String...) -> [Double] {
        guard let values = firstValue(names) as? [Any] else {
            return []
        }
        return values.compactMap(FlexObject.flexNumber)
    }

    private func firstValue(_ names: [String]) -> Any? {
        for name in names {
            if let found = self[name] {
                return found
            }
        }
        return nil
    }
}

extension FlexObject {
    static func from(_ any: Any?) -> FlexObject? {
        guard let dict = any as? [String: Any] else {
            return nil
        }
        return FlexObject(dict)
    }

    static func flexString(_ any: Any?) -> String? {
        guard let any else {
            return nil
        }
        if let text = any as? String {
            return text
        }
        if let flag = any as? Bool {
            return flag ? "1" : "0"
        }
        if let number = any as? Double {
            return number == number.rounded() && abs(number) < 1e15
                ? String(Int(number))
                : String(number)
        }
        if let boxed = any as? NSNumber {
            return boxed.stringValue
        }
        return nil
    }

    static func flexNumber(_ any: Any?) -> Double? {
        guard let any else {
            return nil
        }
        if let number = any as? Double {
            return number
        }
        if let integer = any as? Int {
            return Double(integer)
        }
        if let flag = any as? Bool {
            return flag ? 1 : 0
        }
        if let text = any as? String {
            return Double(text)
        }
        if let boxed = any as? NSNumber {
            return boxed.doubleValue
        }
        return nil
    }

    static func flexInt(_ any: Any?) -> Int? {
        guard let any else {
            return nil
        }
        if let integer = any as? Int {
            return integer
        }
        if let number = any as? Double {
            return Int(number)
        }
        if let flag = any as? Bool {
            return flag ? 1 : 0
        }
        if let text = any as? String {
            return Int(text)
        }
        if let boxed = any as? NSNumber {
            return boxed.intValue
        }
        return nil
    }

    static func flexBool(_ any: Any?) -> Bool? {
        guard let any else {
            return nil
        }
        if let flag = any as? Bool {
            return flag
        }
        if let text = any as? String {
            switch text.lowercased() {
            case "true", "1", "authed": return true
            case "false", "0", "unauth", "none": return false
            default: return nil
            }
        }
        if let integer = any as? Int {
            return integer != 0
        }
        if let number = any as? Double {
            return number != 0
        }
        if let boxed = any as? NSNumber {
            return boxed.boolValue
        }
        return nil
    }
}
