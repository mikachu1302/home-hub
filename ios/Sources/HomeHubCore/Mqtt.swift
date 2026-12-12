import Foundation

public struct MqttError: Error, Equatable {
    public let message: String
    public init(_ message: String) { self.message = message }
}

/// A packet from the broker; only what the Hisense TV's remote protocol needs (docs/PROTOCOLS.md).
public enum MqttPacket: Equatable {
    /// The answer to CONNECT; code 0 = accepted, 4 = bad user name or password, 5 = not authorised.
    case connAck(code: Int)
    case publish(topic: String, payload: String)
    case subAck
    case pingResp
    /// Any other packet type; ignored.
    case other(type: Int)
}

/// The few MQTT 3.1.1 packets the TV's remote protocol uses, written by hand (no library: connect, subscribe and
/// publish at QoS 0 and the keep-alive ping are all there is). Cases: spec/fixtures/vidaa.json, "mqtt".
public enum Mqtt {
    public static let pingReq: [UInt8] = [0xC0, 0]
    public static let disconnect: [UInt8] = [0xE0, 0]

    /// A larger packet than this is not something the TV sends: the connection is dropped instead of buffering it.
    public static let maxPacket = 1 << 20

    /// CONNECT with a clean session, user name and password.
    public static func connect(clientId: String, username: String, password: String, keepAliveSeconds: Int) -> [UInt8] {
        var body = text("MQTT")
        body.append(4) // protocol level 3.1.1
        body.append(0xC2) // user name, password, clean session
        body.append(UInt8(keepAliveSeconds >> 8 & 0xFF))
        body.append(UInt8(keepAliveSeconds & 0xFF))
        body += text(clientId) + text(username) + text(password)
        return packet(0x10, body)
    }

    /// SUBSCRIBE to one topic at QoS 0; `packetId` 1..65535.
    public static func subscribe(packetId: Int, topic: String) -> [UInt8] {
        packet(0x82, [UInt8(packetId >> 8 & 0xFF), UInt8(packetId & 0xFF)] + text(topic) + [0])
    }

    /// PUBLISH at QoS 0, not retained.
    public static func publish(topic: String, payload: String) -> [UInt8] { packet(0x30, text(topic) + Array(payload.utf8)) }

    private static func text(_ s: String) -> [UInt8] {
        let bytes = Array(s.utf8.prefix(0xFFFF))
        return [UInt8(bytes.count >> 8), UInt8(bytes.count & 0xFF)] + bytes
    }

    private static func packet(_ header: UInt8, _ body: [UInt8]) -> [UInt8] {
        var out = [header]
        var n = body.count
        repeat {
            let digit = UInt8(n & 0x7F)
            n >>= 7
            out.append(n > 0 ? digit | 0x80 : digit)
        } while n > 0
        return out + body
    }
}

/// Cuts the byte stream from the broker into packets; bytes arrive in any chunks.
public struct MqttReader {
    private var buffer: [UInt8] = []

    public init() {}

    /// Adds `bytes` and returns every packet that is now complete. Throws `MqttError` on a malformed stream.
    public mutating func feed(_ bytes: [UInt8]) throws -> [MqttPacket] {
        buffer += bytes
        var packets: [MqttPacket] = []
        while true {
            if buffer.count < 2 { break }
            var length = 0
            var used = 1
            var complete = false
            while used < buffer.count {
                let b = Int(buffer[used])
                length |= (b & 0x7F) << (7 * (used - 1))
                used += 1
                if b & 0x80 == 0 {
                    complete = true
                    break
                }
                if used > 4 { throw MqttError("malformed packet length") }
            }
            if !complete { break }
            if length > Mqtt.maxPacket { throw MqttError("packet too large") }
            if buffer.count < used + length { break }
            packets.append(try Self.parse(Int(buffer[0]), Array(buffer[used..<(used + length)])))
            buffer.removeFirst(used + length)
        }
        return packets
    }

    private static func parse(_ header: Int, _ body: [UInt8]) throws -> MqttPacket {
        switch header >> 4 {
        case 2:
            guard body.count >= 2 else { throw MqttError("malformed CONNACK") }
            return .connAck(code: Int(body[1]))
        case 3:
            guard body.count >= 2 else { throw MqttError("malformed PUBLISH") }
            let topicLength = Int(body[0]) << 8 | Int(body[1])
            // QoS 1 and 2 carry a packet id after the topic (not expected: every subscription asks for QoS 0).
            let start = 2 + topicLength + ((header >> 1) & 3 > 0 ? 2 : 0)
            guard start <= body.count else { throw MqttError("malformed PUBLISH") }
            return .publish(topic: String(decoding: body[2..<(2 + topicLength)], as: UTF8.self), payload: String(decoding: body[start...], as: UTF8.self))
        case 9: return .subAck
        case 13: return .pingResp
        default: return .other(type: header >> 4)
        }
    }
}
