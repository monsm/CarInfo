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
        for (k, v) in raw where k.lowercased() == lowered {
            if !(v is NSNull) {
                return v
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
        guard let v = firstValue(names) else { return [] }
        if let arr = v as? [Any] {
            return arr.compactMap { item -> FlexObject? in
                guard let dict = item as? [String: Any] else { return nil }
                return FlexObject(dict)
            }
        }
        return []
    }

    func object(_ names: String...) -> FlexObject? {
        guard let dict = firstValue(names) as? [String: Any] else { return nil }
        return FlexObject(dict)
    }

    func any(_ names: String...) -> Any? {
        firstValue(names)
    }

    func doubleArray(_ names: String...) -> [Double] {
        guard let v = firstValue(names) as? [Any] else { return [] }
        return v.compactMap(Double.flex)
    }

    private func firstValue(_ names: [String]) -> Any? {
        for n in names {
            if let v = self[n] {
                return v
            }
        }
        return nil
    }
}

extension FlexObject {
    static func from(_ any: Any?) -> FlexObject? {
        guard let dict = any as? [String: Any] else { return nil }
        return FlexObject(dict)
    }
}
