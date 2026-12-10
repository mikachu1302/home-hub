import Foundation
#if canImport(Compression)
import Compression
#endif

/// Raw deflate (RFC 1951, no zlib header), the compression of the setup link (docs/SHARING.md). Inflating is pure
/// Swift, so the core reads links on Linux too. Deflating uses Apple's zlib where it exists (as small as Android's)
/// and a simple pure-Swift encoder (fixed Huffman codes) elsewhere; both produce standard deflate data.
public enum Deflate {
    public struct Failure: Error {}
    public struct TooLarge: Error {}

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
    public static func inflate(_ input: [UInt8], limit: Int = 64 * 1024) throws -> [UInt8] {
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

    public static func deflate(_ input: [UInt8]) -> [UInt8] {
        #if canImport(Compression)
        if let packed = apple(input) { return packed }
        #endif
        return fixedHuffman(input)
    }

    #if canImport(Compression)
    private static func apple(_ input: [UInt8]) -> [UInt8]? {
        guard !input.isEmpty else { return nil }
        var out = [UInt8](repeating: 0, count: input.count + 1024)
        let n = compression_encode_buffer(&out, out.count, input, input.count, nil, COMPRESSION_ZLIB)
        return n == 0 ? nil : Array(out[0..<n])
    }
    #endif

    private struct Writer {
        var out = [UInt8]()
        var buf = 0
        var count = 0

        mutating func put(_ value: Int, _ n: Int) {
            buf |= value << count
            count += n
            while count >= 8 {
                out.append(UInt8(buf & 0xff))
                buf >>= 8
                count -= 8
            }
        }

        /// A Huffman code goes out most significant bit first.
        mutating func code(_ value: Int, _ n: Int) {
            var reversed = 0
            for i in 0..<n where value & (1 << i) != 0 { reversed |= 1 << (n - 1 - i) }
            put(reversed, n)
        }

        mutating func finish() -> [UInt8] {
            if count > 0 { out.append(UInt8(buf & 0xff)) }
            return out
        }
    }

    private static func literal(_ w: inout Writer, _ v: Int) {
        switch v {
        case 0..<144: w.code(0x30 + v, 8)
        case 144..<256: w.code(0x190 + v - 144, 9)
        case 256..<280: w.code(v - 256, 7)
        default: w.code(0xC0 + v - 280, 8)
        }
    }

    /// One block with the fixed codes and LZ77 matches (hash chains); standard data every inflater reads.
    static func fixedHuffman(_ input: [UInt8]) -> [UInt8] {
        var w = Writer()
        w.put(1, 1) // last block
        w.put(1, 2) // fixed codes
        var heads = [Int: [Int]]()
        var i = 0
        let n = input.count
        func key(_ p: Int) -> Int { Int(input[p]) << 16 | Int(input[p + 1]) << 8 | Int(input[p + 2]) }
        func remember(_ p: Int) {
            guard p + 3 <= n else { return }
            var chain = heads[key(p), default: []]
            chain.append(p)
            if chain.count > 64 { chain.removeFirst() }
            heads[key(p)] = chain
        }
        while i < n {
            var bestLen = 0, bestDist = 0
            if i + 3 <= n, let chain = heads[key(i)] {
                for p in chain.reversed() where i - p <= 32768 {
                    var l = 0
                    while l < 258, i + l < n, input[p + l] == input[i + l] { l += 1 }
                    if l > bestLen { bestLen = l; bestDist = i - p }
                    if l == 258 { break }
                }
            }
            if bestLen >= 3 {
                let li = lengthBase.lastIndex(where: { $0 <= bestLen })!
                literal(&w, 257 + li)
                w.put(bestLen - lengthBase[li], lengthExtra[li])
                let di = distBase.lastIndex(where: { $0 <= bestDist })!
                w.code(di, 5)
                w.put(bestDist - distBase[di], distExtra[di])
                for k in 0..<bestLen { remember(i + k) }
                i += bestLen
            } else {
                literal(&w, Int(input[i]))
                remember(i)
                i += 1
            }
        }
        literal(&w, 256)
        return w.finish()
    }
}

/// base64url without padding, as the setup link carries its data.
public enum Base64Url {
    public static func encode(_ bytes: [UInt8]) -> String {
        Data(bytes).base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// Nil when [text] has characters outside the base64url alphabet (or a length no encoder makes).
    public static func decode(_ text: String) -> [UInt8]? {
        guard text.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" || $0 == "=") }) else { return nil }
        var s = text.replacingOccurrences(of: "=", with: "").replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        if s.count % 4 == 1 { return nil }
        while s.count % 4 != 0 { s += "=" }
        return Data(base64Encoded: s).map { [UInt8]($0) }
    }
}
