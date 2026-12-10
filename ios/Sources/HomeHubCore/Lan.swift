import Foundation

/// True when [address] (4 or 16 raw bytes) can only be on the local network or this device: IPv4 10/8, 172.16/12,
/// 192.168/16, link-local 169.254/16, loopback 127/8; IPv6 unique-local fc00::/7, link-local fe80::/10, loopback ::1,
/// and IPv4-mapped forms of the above. The LAN-only client refuses every other address (AGENTS.md, hard rules).
public func isLanAddress(_ address: [UInt8]) -> Bool {
    func u(_ i: Int) -> Int { Int(address[i]) }
    switch address.count {
    case 4:
        return u(0) == 10 || (u(0) == 172 && (16...31).contains(u(1))) || (u(0) == 192 && u(1) == 168)
            || (u(0) == 169 && u(1) == 254) || u(0) == 127
    case 16:
        let loopback = (0..<15).allSatisfy { u($0) == 0 } && u(15) == 1
        let mapped = (0..<10).allSatisfy { u($0) == 0 } && u(10) == 0xff && u(11) == 0xff
        if loopback { return true }
        if mapped { return isLanAddress(Array(address[12..<16])) }
        if u(0) & 0xfe == 0xfc { return true }
        if u(0) == 0xfe && u(1) & 0xc0 == 0x80 { return true }
        return false
    default:
        return false
    }
}

/// The raw bytes of an IPv4 or IPv6 literal ("192.0.2.1", "fe80::1", "::ffff:10.0.0.1"); nil for anything else
/// (host names included: those are resolved first, and every address they give is checked).
public func parseIpLiteral(_ text: String) -> [UInt8]? {
    var s = text.trimmingCharacters(in: .whitespaces)
    if s.hasPrefix("[") && s.hasSuffix("]") { s = String(s.dropFirst().dropLast()) }
    if let pct = s.firstIndex(of: "%") { s = String(s[..<pct]) }
    if let v4 = parseIpv4(s) { return v4 }
    guard s.contains(":") else { return nil }
    var tail4: [UInt8] = []
    var body = s
    if let lastColon = s.lastIndex(of: ":"), s[s.index(after: lastColon)...].contains(".") {
        guard let v4 = parseIpv4(String(s[s.index(after: lastColon)...])) else { return nil }
        tail4 = v4
        body = String(s[...lastColon]) + "0:0"
    }
    let halves = body.components(separatedBy: "::")
    guard halves.count <= 2 else { return nil }
    func groups(_ part: String) -> [UInt16]? {
        if part.isEmpty { return [] }
        var out = [UInt16]()
        for g in part.split(separator: ":", omittingEmptySubsequences: false) {
            // Hex digits only: UInt16(_:radix:) would also take a sign ("+1").
            guard !g.isEmpty, g.count <= 4, g.allSatisfy({ $0.isASCII && $0.isHexDigit }), let v = UInt16(g, radix: 16) else { return nil }
            out.append(v)
        }
        return out
    }
    guard let head = groups(halves[0]) else { return nil }
    var all = head
    if halves.count == 2 {
        guard let tail = groups(halves[1]), head.count + tail.count < 8 else { return nil }
        all += [UInt16](repeating: 0, count: 8 - head.count - tail.count) + tail
    }
    guard all.count == 8 else { return nil }
    var bytes = all.flatMap { [UInt8($0 >> 8), UInt8($0 & 0xff)] }
    if !tail4.isEmpty { bytes.replaceSubrange(12..<16, with: tail4) }
    return bytes
}

private func parseIpv4(_ s: String) -> [UInt8]? {
    let parts = s.split(separator: ".", omittingEmptySubsequences: false)
    guard parts.count == 4 else { return nil }
    var out = [UInt8]()
    for p in parts {
        // Decimal ASCII digits only (a leading zero is still decimal, as Java reads it; never octal).
        guard !p.isEmpty, p.count <= 3, p.allSatisfy({ $0.isASCII && $0.isNumber }), let v = Int(p), v <= 255 else { return nil }
        out.append(UInt8(v))
    }
    return out
}

/// The address as a literal no resolver can read differently ("10.0.0.1", "fe80:0:0:0:0:0:0:1"): what the app connects
/// to after checking [address] with `isLanAddress`, never the text the user typed ("010.0.0.1" is octal to some).
public func ipLiteral(_ address: [UInt8]) -> String {
    if address.count == 4 { return address.map(String.init).joined(separator: ".") }
    return stride(from: 0, to: address.count, by: 2).map { String(UInt16(address[$0]) << 8 | UInt16(address[$0 + 1]), radix: 16) }
        .joined(separator: ":")
}
