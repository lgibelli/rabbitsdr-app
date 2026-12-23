import Foundation
#if canImport(CryptoKit) && !PORTABLE
import CryptoKit
#endif

/// How MeshCore stations sign what they announce (Ed25519), so that nobody can speak in their name and nothing damaged counts.
/// Nothing here is encrypted. The Mac brings all this along; elsewhere it's worked out by hand.
enum Signatures {
    #if canImport(CryptoKit) && !PORTABLE
    static func fits(_ signature: [UInt8], key: [UInt8], for message: [UInt8]) -> Bool { (try? Curve25519.Signing.PublicKey(rawRepresentation: key))?.isValidSignature(signature, for: message) == true }
    /// `secret` is any 32 bytes.
    static func key(of secret: [UInt8]) -> [UInt8] { Array(try! Curve25519.Signing.PrivateKey(rawRepresentation: secret).publicKey.rawRepresentation) }
    static func sign(_ message: [UInt8], with secret: [UInt8]) -> [UInt8] { Array(try! Curve25519.Signing.PrivateKey(rawRepresentation: secret).signature(for: message)) }
    static func sha256(_ b: [UInt8]) -> [UInt8] { Array(SHA256.hash(data: b)) }
    #else
    static func fits(_ signature: [UInt8], key: [UInt8], for message: [UInt8]) -> Bool { Ed25519.fits(signature, key: key, for: message) }
    /// `secret` is any 32 bytes.
    static func key(of secret: [UInt8]) -> [UInt8] { Ed25519.key(of: secret) }
    static func sign(_ message: [UInt8], with secret: [UInt8]) -> [UInt8] { Ed25519.sign(message, with: secret) }
    static func sha256(_ b: [UInt8]) -> [UInt8] { SHA2.sha256(b) }
    #endif
}

/// SHA-256 and SHA-512, after FIPS 180-4.
enum SHA2 {
    /// The first bits behind the point of the square roots of the first 8 primes, and of the cube roots of the first 80. SHA-256 takes half of each.
    private static let roots: [UInt64] = [0x6A09_E667_F3BC_C908, 0xBB67_AE85_84CA_A73B, 0x3C6E_F372_FE94_F82B, 0xA54F_F53A_5F1D_36F1, 0x510E_527F_ADE6_82D1, 0x9B05_688C_2B3E_6C1F, 0x1F83_D9AB_FB41_BD6B, 0x5BE0_CD19_137E_2179]
    private static let cubes: [UInt64] = [
        0x428A_2F98_D728_AE22, 0x7137_4491_23EF_65CD, 0xB5C0_FBCF_EC4D_3B2F, 0xE9B5_DBA5_8189_DBBC, 0x3956_C25B_F348_B538, 0x59F1_11F1_B605_D019, 0x923F_82A4_AF19_4F9B, 0xAB1C_5ED5_DA6D_8118,
        0xD807_AA98_A303_0242, 0x1283_5B01_4570_6FBE, 0x2431_85BE_4EE4_B28C, 0x550C_7DC3_D5FF_B4E2, 0x72BE_5D74_F27B_896F, 0x80DE_B1FE_3B16_96B1, 0x9BDC_06A7_25C7_1235, 0xC19B_F174_CF69_2694,
        0xE49B_69C1_9EF1_4AD2, 0xEFBE_4786_384F_25E3, 0x0FC1_9DC6_8B8C_D5B5, 0x240C_A1CC_77AC_9C65, 0x2DE9_2C6F_592B_0275, 0x4A74_84AA_6EA6_E483, 0x5CB0_A9DC_BD41_FBD4, 0x76F9_88DA_8311_53B5,
        0x983E_5152_EE66_DFAB, 0xA831_C66D_2DB4_3210, 0xB003_27C8_98FB_213F, 0xBF59_7FC7_BEEF_0EE4, 0xC6E0_0BF3_3DA8_8FC2, 0xD5A7_9147_930A_A725, 0x06CA_6351_E003_826F, 0x1429_2967_0A0E_6E70,
        0x27B7_0A85_46D2_2FFC, 0x2E1B_2138_5C26_C926, 0x4D2C_6DFC_5AC4_2AED, 0x5338_0D13_9D95_B3DF, 0x650A_7354_8BAF_63DE, 0x766A_0ABB_3C77_B2A8, 0x81C2_C92E_47ED_AEE6, 0x9272_2C85_1482_353B,
        0xA2BF_E8A1_4CF1_0364, 0xA81A_664B_BC42_3001, 0xC24B_8B70_D0F8_9791, 0xC76C_51A3_0654_BE30, 0xD192_E819_D6EF_5218, 0xD699_0624_5565_A910, 0xF40E_3585_5771_202A, 0x106A_A070_32BB_D1B8,
        0x19A4_C116_B8D2_D0C8, 0x1E37_6C08_5141_AB53, 0x2748_774C_DF8E_EB99, 0x34B0_BCB5_E19B_48A8, 0x391C_0CB3_C5C9_5A63, 0x4ED8_AA4A_E341_8ACB, 0x5B9C_CA4F_7763_E373, 0x682E_6FF3_D6B2_B8A3,
        0x748F_82EE_5DEF_B2FC, 0x78A5_636F_4317_2F60, 0x84C8_7814_A1F0_AB72, 0x8CC7_0208_1A64_39EC, 0x90BE_FFFA_2363_1E28, 0xA450_6CEB_DE82_BDE9, 0xBEF9_A3F7_B2C6_7915, 0xC671_78F2_E372_532B,
        0xCA27_3ECE_EA26_619C, 0xD186_B8C7_21C0_C207, 0xEADA_7DD6_CDE0_EB1E, 0xF57D_4F7F_EE6E_D178, 0x06F0_67AA_7217_6FBA, 0x0A63_7DC5_A2C8_98A6, 0x113F_9804_BEF9_0DAE, 0x1B71_0B35_131C_471B,
        0x28DB_77F5_2304_7D84, 0x32CA_AB7B_40C7_2493, 0x3C9E_BE0A_15C9_BEBC, 0x431D_67C4_9C10_0D4C, 0x4CC5_D4BE_CB3E_42B6, 0x597F_299C_FC65_7E2A, 0x5FCB_6FAB_3AD6_FAEC, 0x6C44_198C_4A47_5817
    ]
    private static let halves = cubes.prefix(64).map { UInt32($0 >> 32) }

    static func sha256(_ b: [UInt8]) -> [UInt8] { hash(b, roots.map { UInt32($0 >> 32) }, halves, [2, 13, 22, 6, 11, 25, 7, 18, 3, 17, 19, 10]) }
    static func sha512(_ b: [UInt8]) -> [UInt8] { hash(b, roots, cubes, [28, 34, 39, 14, 18, 41, 1, 8, 7, 19, 61, 6]) }

    private static func hash<W: FixedWidthInteger & UnsignedInteger>(_ b: [UInt8], _ start: [W], _ k: [W], _ r: [Int]) -> [UInt8] {
        let size = W.bitWidth / 8, block = 16 * size
        func turn(_ v: W, _ n: Int) -> W { v >> W(n) | v << W(W.bitWidth - n) }
        let whole = (b.count + 1 + 2 * size + block - 1) / block * block, bits = b.count * 8
        let all = b + [0x80] + [UInt8](repeating: 0, count: whole - b.count - 9) + (0..<8).map { UInt8(bits >> (56 - 8 * $0) & 255) }
        var state = start
        for at in stride(from: 0, to: all.count, by: block) {
            var w = (0..<16).map { i in all[at + i * size..<at + (i + 1) * size].reduce(W(0)) { $0 << 8 | W($1) } }
            for i in 16..<k.count {
                let x = w[i - 15], y = w[i - 2]
                let s = turn(x, r[6]) ^ turn(x, r[7]) ^ x >> W(r[8]), t = turn(y, r[9]) ^ turn(y, r[10]) ^ y >> W(r[11])
                w.append(w[i - 16] &+ s &+ w[i - 7] &+ t)
            }
            var s = state
            for i in k.indices {
                let e = s[4], a = s[0]
                let one = s[7] &+ (turn(e, r[3]) ^ turn(e, r[4]) ^ turn(e, r[5])) &+ (e & s[5] ^ ~e & s[6]) &+ k[i] &+ w[i]
                let two = (turn(a, r[0]) ^ turn(a, r[1]) ^ turn(a, r[2])) &+ (a & s[1] ^ a & s[2] ^ s[1] & s[2])
                s = [one &+ two, a, s[1], s[2], s[3] &+ one, e, s[5], s[6]]
            }
            state = zip(state, s).map { $0 &+ $1 }
        }
        return state.flatMap { v in (0..<size).map { UInt8(truncatingIfNeeded: v >> W(8 * (size - 1 - $0))) } }
    }
}

/// Ed25519 after RFC 8032, written to be short. How long it takes depends on the numbers, so it may check signatures and sign
/// for the demo's made-up stations, but must never be used with a secret that matters.
enum Ed25519 {
    /// A number below 2²⁵⁵ − 19, in five pieces of 51 bits.
    private struct Number: Equatable {
        var a: UInt64, b: UInt64, c: UInt64, d: UInt64, e: UInt64
        static let mask: UInt64 = 1 << 51 - 1
        static let zero = Number(a: 0, b: 0, c: 0, d: 0, e: 0), one = Number(a: 1, b: 0, c: 0, d: 0, e: 0)

        init(a: UInt64, b: UInt64, c: UInt64, d: UInt64, e: UInt64) { self.a = a; self.b = b; self.c = c; self.d = d; self.e = e }
        init(_ v: [UInt8]) {
            func piece(_ bit: Int) -> UInt64 { (0..<8).reduce(0) { let i = bit / 8 + $1; return $0 | (i < 32 ? UInt64(v[i]) << (8 * UInt64($1)) : 0) } >> UInt64(bit % 8) & Self.mask }
            self.init(a: piece(0), b: piece(51), c: piece(102), d: piece(153), e: piece(204))
        }
        /// The number itself and not one that is equal to it, as 32 bytes.
        var bytes: [UInt8] {
            var x = settled.settled
            // Adding 19 runs over exactly when it's too large.
            var q = (x.a + 19) >> 51
            for v in [x.b, x.c, x.d, x.e] { q = (v + q) >> 51 }
            x.a += 19 * q
            x.b += x.a >> 51; x.a &= Self.mask; x.c += x.b >> 51; x.b &= Self.mask; x.d += x.c >> 51; x.c &= Self.mask; x.e += x.d >> 51; x.d &= Self.mask; x.e &= Self.mask
            let p = [x.a, x.b, x.c, x.d, x.e]
            return (0..<32).map { i in
                let bit = 8 * i, k = bit / 51, s = UInt64(bit % 51)
                return UInt8(truncatingIfNeeded: p[k] >> s | (s > 43 && k < 4 ? p[k + 1] << (51 - s) : 0))
            }
        }
        /// Every piece small again.
        private var settled: Number {
            Number(a: a & Self.mask + 19 * (e >> 51), b: b & Self.mask + a >> 51, c: c & Self.mask + b >> 51, d: d & Self.mask + c >> 51, e: e & Self.mask + d >> 51)
        }
        static func + (x: Number, y: Number) -> Number { Number(a: x.a + y.a, b: x.b + y.b, c: x.c + y.c, d: x.d + y.d, e: x.e + y.e).settled }
        /// Four times 2²⁵⁵ − 19 is added first, so that nothing falls below 0.
        static func - (x: Number, y: Number) -> Number {
            Number(a: x.a + 0x1F_FFFF_FFFF_FFB4 - y.a, b: x.b + 0x1F_FFFF_FFFF_FFFC - y.b, c: x.c + 0x1F_FFFF_FFFF_FFFC - y.c, d: x.d + 0x1F_FFFF_FFFF_FFFC - y.d, e: x.e + 0x1F_FFFF_FFFF_FFFC - y.e).settled
        }
        static func * (x: Number, y: Number) -> Number {
            func m(_ p: UInt64, _ q: UInt64) -> UInt128 { UInt128(p) * UInt128(q) }
            let b = 19 * y.b, c = 19 * y.c, d = 19 * y.d, e = 19 * y.e
            var r0 = m(x.a, y.a) + m(x.b, e) + m(x.c, d) + m(x.d, c) + m(x.e, b)
            var r1 = m(x.a, y.b) + m(x.b, y.a) + m(x.c, e) + m(x.d, d) + m(x.e, c)
            var r2 = m(x.a, y.c) + m(x.b, y.b) + m(x.c, y.a) + m(x.d, e) + m(x.e, d)
            var r3 = m(x.a, y.d) + m(x.b, y.c) + m(x.c, y.b) + m(x.d, y.a) + m(x.e, e)
            var r4 = m(x.a, y.e) + m(x.b, y.d) + m(x.c, y.c) + m(x.d, y.b) + m(x.e, y.a)
            let mask = UInt128(Self.mask)
            r1 += r0 >> 51; r0 &= mask; r2 += r1 >> 51; r1 &= mask; r3 += r2 >> 51; r2 &= mask; r4 += r3 >> 51; r3 &= mask
            r0 += 19 * (r4 >> 51); r4 &= mask; r1 += r0 >> 51; r0 &= mask
            return Number(a: UInt64(r0), b: UInt64(r1), c: UInt64(r2), d: UInt64(r3), e: UInt64(r4))
        }
        /// To the power of 2ⁿ − `less`. For `n` 255 and 21 that is one divided by it.
        func power(_ n: Int, less: Int) -> Number {
            // All bits are ones, but for the last five.
            let low = 32 - less
            return (0..<n).reversed().reduce(Number.one) { r, bit in let s = r * r; return bit >= 5 || low >> bit & 1 == 1 ? s * self : s }
        }
        var isZero: Bool { bytes.allSatisfy { $0 == 0 } }
        var isOdd: Bool { bytes[0] & 1 == 1 }
    }

    /// A point of the curve −x² + y² = 1 + d·x²·y², as X/Z, Y/Z and T = XY/Z.
    private struct Point {
        var x: Number, y: Number, z: Number, t: Number
        static let d = Number(a: 0x34DCA135978A3, b: 0x1A8283B156EBD, c: 0x5E7A26001C029, d: 0x739C663A03CBB, e: 0x52036CEE2B6FF)
        /// The square root of −1.
        static let root = Number(a: 0x61B274A0EA0B0, b: 0xD5A5FC8F189D, c: 0x7EF5E9CBD0C60, d: 0x78595A6804C9E, e: 0x2B8324804FC1D)
        static let nothing = Point(x: .zero, y: .one, z: .one, t: .zero)
        static let base = Point([0x58] + [UInt8](repeating: 0x66, count: 31))!

        init(x: Number, y: Number, z: Number, t: Number) { self.x = x; self.y = y; self.z = z; self.t = t }
        /// From 32 bytes: y, and in the highest bit whether x is odd. Nil if no such point exists.
        init?(_ b: [UInt8]) {
            guard b.count == 32 else { return nil }
            var v = b
            v[31] &= 0x7F
            let y = Number(v), isOdd = b[31] >> 7 == 1
            guard y.bytes == v else { return nil }
            // x² = (y² − 1) / (d·y² + 1), and the root comes out with the power of (p + 3) / 8.
            let square = (y * y - .one) * (Self.d * y * y + .one).power(255, less: 21)
            var x = square.power(252, less: 2)
            if !(x * x - square).isZero { x = x * Self.root }
            guard (x * x - square).isZero, !(x.isZero && isOdd) else { return nil }
            if x.isOdd != isOdd { x = .zero - x }
            self.init(x: x, y: y, z: .one, t: x * y)
        }
        var bytes: [UInt8] {
            let i = z.power(255, less: 21)
            var b = (y * i).bytes
            if (x * i).isOdd { b[31] |= 0x80 }
            return b
        }
        static func + (p: Point, q: Point) -> Point {
            let a = (p.y - p.x) * (q.y - q.x), b = (p.y + p.x) * (q.y + q.x), c = p.t * (d + d) * q.t, z = p.z * (q.z + q.z)
            let e = b - a, f = z - c, g = z + c, h = b + a
            return Point(x: e * f, y: g * h, z: f * g, t: e * h)
        }
        static prefix func - (p: Point) -> Point { Point(x: .zero - p.x, y: p.y, z: p.z, t: .zero - p.t) }
        /// So many times this point. `n` begins with the lowest byte.
        func times(_ n: [UInt8]) -> Point {
            (0..<8 * n.count).reversed().reduce(.nothing) { r, bit in let s = r + r; return n[bit / 8] >> (bit % 8) & 1 == 1 ? s + self : s }
        }
    }

    /// How many points the curve goes through before it is back at the start: 2²⁵² and a bit.
    private static let order: [UInt32] = [0x5CF5_D3ED, 0x5812_631A, 0xA2F7_9CD6, 0x14DE_F9DE, 0, 0, 0, 0x1000_0000]
    private static func isBelowOrder(_ v: [UInt32]) -> Bool { for i in (0..<8).reversed() where v[i] != order[i] { return v[i] < order[i] }; return false }
    private static func numbers(_ b: [UInt8]) -> [UInt32] { stride(from: 0, to: b.count, by: 4).map { i in (0..<4).reduce(0) { $0 | UInt32(b[i + $1]) << (8 * UInt32($1)) } } }
    /// What is left of a number when it is divided by the order, bit by bit.
    private static func rest(_ v: [UInt32]) -> [UInt8] {
        var r = [UInt32](repeating: 0, count: 8)
        for bit in (0..<32 * v.count).reversed() {
            var carry = v[bit / 32] >> UInt32(bit % 32) & 1
            for i in 0..<8 { (r[i], carry) = (r[i] << 1 | carry, r[i] >> 31) }
            guard !isBelowOrder(r) else { continue }
            var borrow: Int64 = 0
            for i in 0..<8 { let d = Int64(r[i]) - Int64(order[i]) + borrow; r[i] = UInt32(truncatingIfNeeded: d); borrow = d >> 32 }
        }
        return r.flatMap { v in (0..<4).map { UInt8(v >> (8 * $0) & 255) } }
    }

    private static func parts(_ secret: [UInt8]) -> (number: [UInt8], rest: [UInt8]) {
        var h = SHA2.sha512(secret)
        h[0] &= 248; h[31] &= 63; h[31] |= 64
        return (Array(h[..<32]), Array(h[32...]))
    }
    static func key(of secret: [UInt8]) -> [UInt8] { Point.base.times(parts(secret).number).bytes }
    static func sign(_ message: [UInt8], with secret: [UInt8]) -> [UInt8] {
        let (a, tail) = parts(secret), r = rest(numbers(SHA2.sha512(tail + message))), at = Point.base.times(r).bytes
        let k = numbers(rest(numbers(SHA2.sha512(at + key(of: secret) + message)))), n = numbers(a)
        // r + k · a
        var sum = numbers(r) + [UInt32](repeating: 0, count: 9)
        for i in 0..<8 {
            var carry: UInt64 = 0
            for j in 0..<8 { let v = UInt64(k[i]) * UInt64(n[j]) + UInt64(sum[i + j]) + carry; sum[i + j] = UInt32(truncatingIfNeeded: v); carry = v >> 32 }
            var j = i + 8
            while carry > 0 { let v = UInt64(sum[j]) + carry; sum[j] = UInt32(truncatingIfNeeded: v); carry = v >> 32; j += 1 }
        }
        return at + rest(sum)
    }
    static func fits(_ signature: [UInt8], key: [UInt8], for message: [UInt8]) -> Bool {
        guard signature.count == 64, let a = Point(key) else { return false }
        let r = Array(signature[..<32]), s = Array(signature[32...])
        guard isBelowOrder(numbers(s)) else { return false }
        let k = rest(numbers(SHA2.sha512(r + key + message)))
        return (Point.base.times(s) + -a.times(k)).bytes == r
    }
}
