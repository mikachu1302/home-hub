import Foundation

/// A JSON object read the forgiving way Android's org.json does it (`optString`, `optInt`, ...): a missing key or a
/// value of the wrong type gives the default, so a payload from a newer or older app never fails as a whole.
public struct JsonObject {
    public let raw: [String: Any]

    public init(_ raw: [String: Any]) { self.raw = raw }

    /// Parses [text]; nil when it is not a JSON object.
    public init?(text: String) {
        guard let o = Json.parse(text) as? [String: Any] else { return nil }
        raw = o
    }

    public func has(_ key: String) -> Bool { raw[key] != nil }

    public func isNull(_ key: String) -> Bool { raw[key] == nil || raw[key] is NSNull }

    public var keys: [String] { Array(raw.keys) }

    /// A string as is; a number or boolean as text (org.json does the same); "" when missing or null.
    public func optString(_ key: String, _ fallback: String = "") -> String { Json.string(raw[key]) ?? fallback }

    public func optInt(_ key: String, _ fallback: Int = 0) -> Int { Json.int(raw[key]) ?? fallback }

    public func optDouble(_ key: String) -> Double? { Json.double(raw[key]) }

    public func optDouble(_ key: String, _ fallback: Double) -> Double { Json.double(raw[key]) ?? fallback }

    public func optBool(_ key: String, _ fallback: Bool = false) -> Bool { Json.bool(raw[key]) ?? fallback }

    public func optObject(_ key: String) -> JsonObject? { (raw[key] as? [String: Any]).map(JsonObject.init) }

    public func optArray(_ key: String) -> [Any]? { raw[key] as? [Any] }
}

public enum Json {
    static func isBool(_ v: Any?) -> Bool {
        guard let v else { return false }
        #if canImport(ObjectiveC)
        if let n = v as? NSNumber { return CFGetTypeID(n) == CFBooleanGetTypeID() }
        return false
        #else
        // swift-corelibs-foundation reads JSON true/false as its own boolean NSNumber subclass; `is Bool` would also
        // match every 0 and 1.
        if type(of: v) == Bool.self { return true }
        return String(describing: type(of: v)) == "__NSCFBoolean"
        #endif
    }

    public static func string(_ v: Any?) -> String? {
        switch v {
        case nil, is NSNull: return nil
        case let s as String: return s
        default:
            if isBool(v) { return (v as? Bool) == true ? "true" : "false" }
            if let d = double(v) { return d == d.rounded() && abs(d) < 1e15 ? String(Int64(d)) : String(d) }
            return nil
        }
    }

    /// A whole number in Int32's range (org.json's optInt saturates the same way); nil when not a finite number.
    public static func int(_ v: Any?) -> Int? {
        guard let d = double(v) else { return nil }
        return Int(min(max(d.rounded(.towardZero), Double(Int32.min)), Double(Int32.max)))
    }

    /// A finite number, also from text ("7.5"); nil for anything else (NaN and infinities included).
    public static func double(_ v: Any?) -> Double? {
        if isBool(v) { return nil }
        var d: Double?
        if let n = v as? Double { d = n } else if let i = v as? Int { d = Double(i) } else if let s = v as? String {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            // Swift also reads hexadecimal ("0x10"); Java does not.
            d = t.lowercased().contains("x") ? nil : Double(t)
        }
        guard let d, d.isFinite else { return nil }
        return d
    }

    public static func bool(_ v: Any?) -> Bool? {
        if isBool(v) { return v as? Bool }
        if let s = v as? String { return s.lowercased() == "true" ? true : s.lowercased() == "false" ? false : nil }
        return nil
    }

    /// Any JSON value from text (object, array, string, number, ...); nil when it is not JSON.
    public static func parse(_ text: String) -> Any? {
        guard let data = text.data(using: .utf8) else { return nil }
        return try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
    }

    /// Compact JSON text of [value] (objects, arrays, strings, numbers, booleans, NSNull).
    public static func text(_ value: Any) -> String {
        var options: JSONSerialization.WritingOptions = [.sortedKeys, .fragmentsAllowed]
        if #available(macOS 10.15, iOS 13.0, *) { options.insert(.withoutEscapingSlashes) }
        guard let data = try? JSONSerialization.data(withJSONObject: value, options: options) else { return "null" }
        return String(decoding: data, as: UTF8.self)
    }

    /// The strings in [array] (anything else as its text, like org.json's `optString`).
    public static func strings(_ array: [Any]?) -> [String] { (array ?? []).map { string($0) ?? "" } }
}
