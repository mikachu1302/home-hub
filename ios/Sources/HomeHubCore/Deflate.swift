import Foundation
#if canImport(Compression)
import Compression
#endif

/// Raw deflate (RFC 1951, no zlib header), the compression of the setup link (docs/SHARING.md). Inflating is pure
/// Swift, so the core reads links on Linux too. Deflating uses Apple's zlib on the phone; elsewhere (the core's tests on
/// Linux) it writes stored blocks, which every inflater reads but which do not compress.
enum Deflate {
    struct Failure: Error {}
    struct TooLarge: Error {}

    // MARK: inflate

    private static let lengthBase = [3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258]
    private static let lengthExtra = [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0]
    private static let distBase = [1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073,
                                   4097, 6145, 8193, 12289, 16385, 24577]
    private static let distExtra = [0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13]
    private static let codeLengthOrder = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15]

    private struct Huffman {
        var count = [Int](repeating: 0, count: 16)
        var symbol: [Int]

        init(_ lengths: [Int]) {
            symbol = [Int](repeating: 0, count: lengths.count)
            for l in lengths { count[l] += 1 }
            count[0] = 0
            var offs = [Int](repeating: 0, count: 16)
            for l in 1..<16 { offs[l] = offs[l - 1] + count[l - 1] }
            for (s, l) in lengths.enumerated() where l != 0 {
                symbol[offs[l]] = s
                offs[l] += 1
            }
        }
    }

    private struct Reader {
        let data: [UInt8]
        var pos = 0
        var bitBuf = 0
        var bitCount = 0

        mutating func bits(_ n: Int) throws -> Int {
            var v = bitBuf
            while bitCount < n {
                guard pos < data.count else { throw Failure() }
                v |= Int(data[pos]) << bitCount
                pos += 1
                bitCount += 8
            }
            bitBuf = v >> n
            bitCount -= n
            return v & ((1 << n) - 1)
        }

        mutating func decode(_ h: Huffman) throws -> Int {
            var code = 0, first = 0, index = 0
            for len in 1..<16 {
                code |= try bits(1)
                let count = h.count[len]
                if code - count < first { return h.symbol[index + (code - first)] }
                index += count
                first += count
                first <<= 1
                code <<= 1
            }
            throw Failure()
        }
    }

    /// Inflates raw deflate data; throws `Failure` for damaged data, `TooLarge` past [limit] bytes.
    static func inflate(_ input: [UInt8], limit: Int = 64 * 1024) throws -> [UInt8] {
        var r = Reader(data: input)
        var out = [UInt8]()
        var last = 0
        repeat {
            last = try r.bits(1)
            switch try r.bits(2) {
            case 0:
                r.bitBuf = 0
                r.bitCount = 0
                guard r.pos + 4 <= input.count else { throw Failure() }
                let len = Int(input[r.pos]) | Int(input[r.pos + 1]) << 8
                let nlen = Int(input[r.pos + 2]) | Int(input[r.pos + 3]) << 8
                guard len == (~nlen & 0xffff), r.pos + 4 + len <= input.count else { throw Failure() }
                out += input[(r.pos + 4)..<(r.pos + 4 + len)]
                r.pos += 4 + len
                if out.count > limit { throw TooLarge() }
            case 1:
                var lengths = [Int](repeating: 8, count: 288)
                for i in 144..<256 { lengths[i] = 9 }
                for i in 256..<280 { lengths[i] = 7 }
                try codes(&r, &out, Huffman(lengths), Huffman([Int](repeating: 5, count: 30)), limit)
            case 2:
                let nlen = try r.bits(5) + 257, ndist = try r.bits(5) + 1, ncode = try r.bits(4) + 4
                guard nlen <= 286, ndist <= 30 else { throw Failure() }
                var cl = [Int](repeating: 0, count: 19)
                for i in 0..<ncode { cl[codeLengthOrder[i]] = try r.bits(3) }
                let clh = Huffman(cl)
                var lengths = [Int]()
                while lengths.count < nlen + ndist {
                    let sym = try r.decode(clh)
                    switch sym {
                    case 0..<16: lengths.append(sym)
                    case 16:
                        guard let prev = lengths.last else { throw Failure() }
                        lengths += [Int](repeating: prev, count: 3 + (try r.bits(2)))
                    case 17: lengths += [Int](repeating: 0, count: 3 + (try r.bits(3)))
                    default: lengths += [Int](repeating: 0, count: 11 + (try r.bits(7)))
                    }
                }
                guard lengths.count == nlen + ndist else { throw Failure() }
                try codes(&r, &out, Huffman(Array(lengths[0..<nlen])), Huffman(Array(lengths[nlen...])), limit)
            default:
                throw Failure()
            }
        } while last == 0
        return out
    }

    private static func codes(_ r: inout Reader, _ out: inout [UInt8], _ lit: Huffman, _ dist: Huffman, _ limit: Int) throws {
        while true {
            let sym = try r.decode(lit)
            if sym < 256 {
                out.append(UInt8(sym))
            } else if sym == 256 {
                return
            } else {
                let i = sym - 257
                guard i < 29 else { throw Failure() }
                let len = lengthBase[i] + (try r.bits(lengthExtra[i]))
                let d = try r.decode(dist)
                guard d < 30 else { throw Failure() }
                let distance = distBase[d] + (try r.bits(distExtra[d]))
                guard distance <= out.count else { throw Failure() }
                let start = out.count - distance
                for k in 0..<len { out.append(out[start + k]) }
            }
            if out.count > limit { throw TooLarge() }
        }
    }

    // MARK: deflate

    static func deflate(_ input: [UInt8]) -> [UInt8] {
        #if canImport(Compression)
        if let packed = apple(input) { return packed }
        #endif
        return stored(input)
    }

    #if canImport(Compression)
    private static func apple(_ input: [UInt8]) -> [UInt8]? {
        guard !input.isEmpty else { return nil }
        var out = [UInt8](repeating: 0, count: input.count + 1024)
        let n = compression_encode_buffer(&out, out.count, input, input.count, nil, COMPRESSION_ZLIB)
        return n == 0 ? nil : Array(out[0..<n])
    }
    #endif

    /// Uncompressed deflate data: stored blocks of up to 65535 bytes.
    static func stored(_ input: [UInt8]) -> [UInt8] {
        var out = [UInt8]()
        var start = 0
        repeat {
            let len = min(65535, input.count - start)
            let last: UInt8 = start + len == input.count ? 1 : 0
            out += [last, UInt8(len & 0xff), UInt8(len >> 8), UInt8(~len & 0xff), UInt8((~len >> 8) & 0xff)]
            out += input[start..<start + len]
            start += len
        } while start < input.count
        return out
    }
}

/// base64url, written without padding as the setup link carries its data; read with or without it (as Java's decoder).
enum Base64Url {
    static func encode(_ bytes: [UInt8]) -> String {
        Data(bytes).base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// Nil when [text] has characters outside the base64url alphabet, padding anywhere but at a full end, or a length
    /// no encoder makes.
    static func decode(_ text: String) -> [UInt8]? {
        let data = text.prefix { $0 != "=" }
        let padding = text.count - data.count
        guard data.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }), data.count % 4 != 1,
              padding == 0 || (text.count % 4 == 0 && padding <= 2 && text.hasSuffix(String(repeating: "=", count: padding))) else { return nil }
        var s = data.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while s.count % 4 != 0 { s += "=" }
        return Data(base64Encoded: s).map { [UInt8]($0) }
    }
}
