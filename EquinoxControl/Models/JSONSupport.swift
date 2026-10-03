import Foundation

// Decoding helpers shared by every Sub Wave model.
//
// Sub Wave adds fields often and omits absent ones, so every model field is
// optional and free-form "kind" strings decode to a `.other(String)` case
// rather than failing. See docs/API_MAP.md → Conventions.

/// Any JSON value. Used for `meta` blobs and other shapes the app only peeks into.
nonisolated enum JSONValue: Codable, Hashable, Sendable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case object([String: JSONValue])
    case array([JSONValue])
    case null

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Double.self) { self = .number(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode([JSONValue].self) { self = .array(v) }
        else { self = .object(try c.decode([String: JSONValue].self)) }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .string(let v): try c.encode(v)
        case .number(let v): try c.encode(v)
        case .bool(let v): try c.encode(v)
        case .object(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .null: try c.encodeNil()
        }
    }

    subscript(key: String) -> JSONValue? {
        if case .object(let o) = self { return o[key] }
        return nil
    }

    var stringValue: String? {
        if case .string(let v) = self { return v }
        return nil
    }

    var numberValue: Double? {
        if case .number(let v) = self { return v }
        return nil
    }
}

/// A point in time that Sub Wave sends either as an ISO-8601 string
/// (`"2026-10-03T12:28:35.481Z"`) or as epoch milliseconds (`1791030515481`).
nonisolated struct Timestamp: Codable, Hashable, Sendable, Comparable {
    let date: Date

    init(_ date: Date) { self.date = date }

    init(epochMilliseconds ms: Double) {
        date = Date(timeIntervalSince1970: ms / 1000)
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let ms = try? c.decode(Double.self) {
            self.init(epochMilliseconds: ms)
            return
        }
        let s = try c.decode(String.self)
        guard let d = Timestamp.parse(s) else {
            throw DecodingError.dataCorruptedError(in: c, debugDescription: "Unrecognised timestamp \(s)")
        }
        self.init(d)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(date.timeIntervalSince1970 * 1000)
    }

    static func < (a: Timestamp, b: Timestamp) -> Bool { a.date < b.date }

    static func parse(_ s: String) -> Date? {
        if let d = try? Date(s, strategy: .iso8601.year().month().day().time(includingFractionalSeconds: true)) {
            return d
        }
        return try? Date(s, strategy: .iso8601)
    }
}

/// A string-backed enum that keeps values it doesn't recognise.
nonisolated protocol LenientEnum: Codable, Hashable, Sendable, RawRepresentable where RawValue == String {
    init(lenient raw: String)
}

nonisolated extension LenientEnum {
    init(from decoder: Decoder) throws {
        self.init(lenient: try decoder.singleValueContainer().decode(String.self))
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(rawValue)
    }
}
