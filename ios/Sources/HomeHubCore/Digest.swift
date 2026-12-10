import Foundation

/// A server's digest challenge (`WWW-Authenticate: Digest …`). [qop] is "auth" or nil (RFC 2069 form).
public struct DigestChallenge: Equatable {
    public let realm: String
    public let nonce: String
    public let qop: String?
    public let opaque: String?
    /// "MD5" (the IR Bridge) or "SHA-256" (Shelly).
    public let algorithm: String
    public init(realm: String, nonce: String, qop: String?, opaque: String?, algorithm: String) {
        self.realm = realm; self.nonce = nonce; self.qop = qop; self.opaque = opaque; self.algorithm = algorithm
    }
}

/// HTTP digest authentication (RFC 2617 / RFC 7616), the login of the IR Bridge (ESPHome) and of Shelly devices.
/// Only MD5 or SHA-256, qop "auth" or none. Cases: spec/fixtures/digest-auth.json.
public enum Digest {
    /// The challenge in [header], or nil when it is not digest or asks for something this client cannot do.
    public static func parseChallenge(_ header: String) -> DigestChallenge? {
        let t = header.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.lowercased().hasPrefix("digest ") else { return nil }
        let p = params(String(t.dropFirst(7)))
        guard let realm = p["realm"], let nonce = p["nonce"] else { return nil }
        let algorithm: String
        switch (p["algorithm"] ?? "MD5").uppercased() {
        case "MD5": algorithm = "MD5"
        case "SHA-256": algorithm = "SHA-256"
        default: return nil
        }
        var qop: String?
        if let offered = p["qop"] {
            guard offered.split(separator: ",").contains(where: { $0.trimmingCharacters(in: .whitespaces).lowercased() == "auth" }) else { return nil }
            qop = "auth"
        }
        return DigestChallenge(realm: realm, nonce: nonce, qop: qop, opaque: p["opaque"], algorithm: algorithm)
    }

    /// The `response` value: H(H(user:realm:password):nonce[:nc:cnonce:qop]:H(method:uri)).
    public static func response(_ c: DigestChallenge, user: String, password: String, method: String, uri: String, nc: String?, cnonce: String?) -> String {
        let h = { (s: String) in hash(c.algorithm, s) }
        let ha1 = h("\(user):\(c.realm):\(password)")
        let ha2 = h("\(method):\(uri)")
        guard let qop = c.qop else { return h("\(ha1):\(c.nonce):\(ha2)") }
        return h("\(ha1):\(c.nonce):\(nc ?? ""):\(cnonce ?? ""):\(qop):\(ha2)")
    }

    /// The full `Authorization` header value; [count] is the request number under this nonce (starts at 1).
    public static func authorization(_ c: DigestChallenge, user: String, password: String, method: String, uri: String, count: Int, cnonce: String) -> String {
        let hexCount = String(count, radix: 16)
        let nc = c.qop == nil ? nil : String(repeating: "0", count: max(0, 8 - hexCount.count)) + hexCount
        let cn = c.qop == nil ? nil : cnonce
        var parts = ["username=\(quote(user))", "realm=\(quote(c.realm))", "nonce=\(quote(c.nonce))", "uri=\(quote(uri))", "algorithm=\(c.algorithm)"]
        if let qop = c.qop, let nc { parts += ["qop=\(qop)", "nc=\(nc)", "cnonce=\(quote(cnonce))"] }
        parts.append("response=\(quote(response(c, user: user, password: password, method: method, uri: uri, nc: nc, cnonce: cn)))")
        if let o = c.opaque { parts.append("opaque=\(quote(o))") }
        return "Digest " + parts.joined(separator: ", ")
    }

    private static func hash(_ algorithm: String, _ s: String) -> String {
        algorithm == "SHA-256" ? SHA256.hex(Array(s.utf8)) : MD5.hex(Array(s.utf8))
    }

    private static func quote(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    /// `key=value` pairs separated by commas; values may be quoted (and then contain commas).
    private static func params(_ text: String) -> [String: String] {
        let s = Array(text)
        var out = [String: String]()
        var i = 0
        while i < s.count {
            while i < s.count && (s[i] == "," || s[i].isWhitespace) { i += 1 }
            guard let eq = s[i...].firstIndex(of: "=") else { break }
            let key = String(s[i..<eq]).trimmingCharacters(in: .whitespaces).lowercased()
            i = eq + 1
            var value = ""
            if i < s.count && s[i] == "\"" {
                i += 1
                while i < s.count && s[i] != "\"" {
                    if s[i] == "\\" && i + 1 < s.count { i += 1 }
                    value.append(s[i]); i += 1
                }
                i += 1
            } else {
                while i < s.count && s[i] != "," { value.append(s[i]); i += 1 }
            }
            out[key] = value.trimmingCharacters(in: .whitespaces)
        }
        return out
    }
}
