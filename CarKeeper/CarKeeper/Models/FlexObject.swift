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
        let value = raw[key]
        if value != nil, !(value is NSNull) {
            return value
        }
        let lowered = key.lowercased()
        for (key, value) in raw where key.lowercased() == lowered {
            if !(value is NSNull) {
                return value
            }
        }
        return nil
    }

    func string(_ names: String...) -> String? {
        firstValue(names).flatMap(String.flex)
    }

    func number(_ names: String...) -> Double? {
        firstValue(names).flatMap(Double.flex)
    }

    func int(_ names: String...) -> Int? {
        firstValue(names).flatMap(Int.flex)
    }

    func bool(_ names: String...) -> Bool? {
        firstValue(names).flatMap(Bool.flex)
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
        return values.compactMap(Double.flex)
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
}
