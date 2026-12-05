//===----------------------------------------------------------------------===//
//
// Added for Wye: this file is not part of SwiftNIO SSH. See README.md beside
// the package. It is under the package's licence, Apache License v2.0.
//
// SPDX-License-Identifier: Apache-2.0
//
//===----------------------------------------------------------------------===//

import Crypto

#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

/// Streamlined NTRU Prime sntrup761: the key encapsulation mechanism of the
/// `sntrup761x25519-sha512` key exchange (RFC 9941).
///
/// One side makes a key pair and sends the public key. The other encapsulates
/// to it, which gives a ciphertext to send back and a secret; the first side
/// decapsulates the ciphertext and has the same secret. No operating system
/// library has this mechanism, so it is written out here, following the
/// reference implementation its designers (Bernstein, Brumley, Chen,
/// Chuengsatiansup, Lange, Marotzke, Peng, Tuveri, van Vredendaal and Yang)
/// put in the public domain, function for function, so that the two can be
/// read side by side. The names in comments are that implementation's.
///
/// The arithmetic is on polynomials with `p` coefficients, taken modulo
/// x^p - x - 1 and with coefficients modulo `q` (the ring R/q) or modulo 3
/// (R/3). A "small" polynomial has coefficients -1, 0 and 1; a "short" one is
/// small with exactly `w` of them not zero.
///
/// Nothing here branches on a secret or uses one as an index, and it divides
/// only by numbers that are public, so that how long it takes says nothing
/// about the key. The loops that do most of the work are written on pointers
/// with `while`: built without optimisation, as the app is while it is being
/// developed, they would otherwise take long enough to notice in every
/// connection.
enum SNTRUP761 {
    static let p = 761
    static let q: Int32 = 4591
    static let w = 286
    /// Coefficients modulo q are kept between -q12 and q12.
    static let q12: Int32 = (q - 1) / 2

    static let publicKeyByteCount = 1158
    static let ciphertextByteCount = 1039
    static let sharedSecretByteCount = 32

    /// A small polynomial, four coefficients to the byte.
    private static let smallByteCount = (p + 3) / 4
    /// A polynomial of R/q whose coefficients are all multiples of 3.
    private static let roundedByteCount = 1007
    private static let hashByteCount = 32
    private static let privateKeyByteCount = 3 * smallByteCount + publicKeyByteCount + hashByteCount

    struct InvalidLength: Error {}
}

// MARK: The mechanism

extension SNTRUP761 {
    struct PrivateKey {
        /// f and 1/g, which decrypt; then the public key, the bytes that
        /// stand in for a message when a ciphertext is not a real one, and
        /// the public key's hash. Held where it is wiped when let go.
        private let bytes: SymmetricKey

        let publicKey: [UInt8]

        init() {
            var generator = CSPRNG()
            self.init(using: &generator)
        }

        /// KEM_KeyGen.
        init<Generator: RandomNumberGenerator>(using generator: inout Generator) {
            // g has to have an inverse in R/3, and most small polynomials do.
            var g: [Int8]
            var gInverse: [Int8]
            var noInverse: Int32
            repeat {
                g = SNTRUP761.smallRandom(using: &generator)
                (gInverse, noInverse) = SNTRUP761.r3Recip(g)
            } while noInverse != 0
            let f = SNTRUP761.shortRandom(using: &generator)
            let h = SNTRUP761.rqMultSmall(SNTRUP761.rqRecip3(f), g)

            let publicKey = SNTRUP761.rqEncode(h)
            var bytes = SNTRUP761.smallEncode(f) + SNTRUP761.smallEncode(gInverse) + publicKey
            bytes += (0..<SNTRUP761.smallByteCount).map { _ in generator.next() as UInt8 }
            bytes += SNTRUP761.hashPrefix(4, publicKey)
            assert(bytes.count == SNTRUP761.privateKeyByteCount)
            self.publicKey = publicKey
            self.bytes = SymmetricKey(data: bytes)
        }

        /// Decap. A ciphertext that was not made for this key gives a secret
        /// all the same, one that nobody else has.
        func decapsulate(_ ciphertext: [UInt8]) throws -> SymmetricKey {
            guard ciphertext.count == SNTRUP761.ciphertextByteCount else { throw InvalidLength() }
            let small = SNTRUP761.smallByteCount
            let key = self.bytes.withUnsafeBytes { Array($0) }
            let f = SNTRUP761.smallDecode(key[..<small])
            let gInverse = SNTRUP761.smallDecode(key[small..<(2 * small)])
            let publicKey = Array(key[(2 * small)..<(2 * small + SNTRUP761.publicKeyByteCount)])
            let rho = key[(2 * small + SNTRUP761.publicKeyByteCount)...].prefix(small)
            let cache = Array(key.suffix(SNTRUP761.hashByteCount))

            let c = SNTRUP761.roundedDecode(ciphertext[..<SNTRUP761.roundedByteCount])
            let r = SNTRUP761.decrypt(c, f: f, gInverse: gInverse)
            // Encrypting what came out has to give the ciphertext back; if
            // not, rho takes the place of what came out.
            let hidden = SNTRUP761.hide(r, publicKey: publicKey, cache: cache)
            var encoded = hidden.encoded
            var difference: UInt8 = 0
            for index in 0..<SNTRUP761.ciphertextByteCount {
                difference |= ciphertext[index] ^ hidden.ciphertext[index]
            }
            let mask = UInt8(truncatingIfNeeded: SNTRUP761.nonzeroMask(Int32(difference)))
            for (index, replacement) in zip(encoded.indices, rho) {
                encoded[index] ^= mask & (encoded[index] ^ replacement)
            }
            return SNTRUP761.hashSession(1 &+ mask, encoded, ciphertext)
        }
    }

    /// Encap: a ciphertext for the holder of `publicKey`, and the secret it
    /// stands for.
    static func encapsulate(publicKey: [UInt8]) throws -> (sharedSecret: SymmetricKey, ciphertext: [UInt8]) {
        var generator = CSPRNG()
        return try self.encapsulate(publicKey: publicKey, using: &generator)
    }

    static func encapsulate<Generator: RandomNumberGenerator>(
        publicKey: [UInt8], using generator: inout Generator
    ) throws -> (sharedSecret: SymmetricKey, ciphertext: [UInt8]) {
        guard publicKey.count == self.publicKeyByteCount else { throw InvalidLength() }
        let r = self.shortRandom(using: &generator)
        let (ciphertext, encoded) = self.hide(r, publicKey: publicKey, cache: self.hashPrefix(4, publicKey))
        return (self.hashSession(1, encoded, ciphertext), ciphertext)
    }

    /// Hide: r encrypted to the public key, followed by a hash that confirms
    /// r; and r's own bytes. `cache` is the public key's hash.
    private static func hide(
        _ r: [Int8], publicKey: [UInt8], cache: [UInt8]
    ) -> (ciphertext: [UInt8], encoded: [UInt8]) {
        let encoded = self.smallEncode(r)
        // Encrypt: h·r, each coefficient rounded to a multiple of 3.
        let hr = self.rqMultSmall(self.rqDecode(publicKey), r)
        let rounded = hr.map { $0 &- Int16(self.f3Freeze(Int32($0))) }
        // HashConfirm.
        let confirmation = self.hashPrefix(2, self.hashPrefix(3, encoded), cache)
        return (self.roundedEncode(rounded) + confirmation, encoded)
    }

    /// Decrypt: the short polynomial a ciphertext was made from. One that
    /// was made from nothing of the kind gives a fixed short polynomial.
    private static func decrypt(_ c: [Int16], f: [Int8], gInverse: [Int8]) -> [Int8] {
        let cf = self.rqMultSmall(c, f)
        let e = cf.map { self.f3Freeze(Int32(self.fqFreeze(3 &* Int32($0)))) }
        let ev = self.r3Mult(e, gInverse)

        var weight: Int32 = 0
        for coefficient in ev {
            weight &+= Int32(coefficient & 1)
        }
        let wrongWeight = Int8(truncatingIfNeeded: self.nonzeroMask(weight &- Int32(self.w)))
        var r = [Int8](repeating: 0, count: self.p)
        for index in 0..<self.p {
            r[index] = index < self.w ? ((ev[index] ^ 1) & ~wrongWeight) ^ 1 : ev[index] & ~wrongWeight
        }
        return r
    }

    /// Hash_prefix: the first half of SHA-512 over a byte that says what the
    /// hash is for, then the parts.
    private static func hashPrefix(_ purpose: UInt8, _ parts: [UInt8]...) -> [UInt8] {
        var hasher = SHA512()
        withUnsafeBytes(of: purpose) { hasher.update(bufferPointer: $0) }
        for part in parts {
            part.withUnsafeBytes { hasher.update(bufferPointer: $0) }
        }
        return Array(hasher.finalize().prefix(self.hashByteCount))
    }

    /// HashSession: the secret, from r's bytes and the ciphertext. `purpose`
    /// is 1 for a ciphertext that decrypted and 0 for one that did not.
    private static func hashSession(_ purpose: UInt8, _ encoded: [UInt8], _ ciphertext: [UInt8]) -> SymmetricKey {
        SymmetricKey(data: self.hashPrefix(purpose, self.hashPrefix(3, encoded), ciphertext))
    }
}

// MARK: Numbers

extension SNTRUP761 {
    /// -1 if x is not zero, else 0.
    @inline(__always)
    static func nonzeroMask(_ x: Int32) -> Int32 {
        (x | (0 &- x)) >> 31
    }

    /// F3_freeze: x modulo 3, as -1, 0 or 1. For x between -16383 and 16383.
    @inline(__always)
    static func f3Freeze(_ x: Int32) -> Int8 {
        // 10923 / 32768 is close enough to a third that this rounds x / 3.
        Int8(truncatingIfNeeded: x &- 3 &* ((10923 &* x &+ 16384) >> 15))
    }

    /// Fq_freeze: x modulo q, between -q12 and q12.
    @inline(__always)
    static func fqFreeze(_ x: Int32) -> Int16 {
        // 935519 is 2^32 / q to the nearest whole number, so the top half of
        // the product is x / q rounded, or one to either side of that.
        var r = x &- self.q &* Int32(truncatingIfNeeded: (Int64(x) &* 935_519 &+ 0x8000_0000) >> 32)
        r &-= self.q & ((self.q12 &- r) >> 31)
        r &+= self.q & ((r &+ self.q12) >> 31)
        return Int16(truncatingIfNeeded: r)
    }

    /// Fq_recip: 1/a modulo q, as a to the power q - 2.
    static func fqRecip(_ a: Int16) -> Int16 {
        var power = a
        var count = 1
        while count < Int(self.q) - 2 {
            power = self.fqFreeze(Int32(a) &* Int32(power))
            count &+= 1
        }
        return power
    }

    /// uint32_divmod_uint14: x divided by m, and what is left over, for m
    /// under 16384. The time it takes depends on m, which is never secret,
    /// and not on x.
    @inline(__always)
    static func divmod(_ x: UInt32, _ m: UInt16) -> (quotient: UInt32, remainder: UInt16) {
        let m = UInt32(m)
        let reciprocal = UInt64(0x8000_0000 / m)
        var x = x
        var quotient: UInt32 = 0
        // Two estimates of the quotient, each leaving less behind, then one
        // step that may have gone too far and is taken back if it has.
        var part = UInt32(truncatingIfNeeded: (UInt64(x) &* reciprocal) >> 31)
        x &-= part &* m
        quotient &+= part
        part = UInt32(truncatingIfNeeded: (UInt64(x) &* reciprocal) >> 31)
        x &-= part &* m
        quotient &+= part
        x &-= m
        quotient &+= 1
        let wentTooFar = 0 &- (x >> 31)
        x &+= wentTooFar & m
        quotient &+= wentTooFar
        return (quotient, UInt16(truncatingIfNeeded: x))
    }

    /// crypto_sort_uint32: sorts by Batcher's merge exchange (Knuth, The Art
    /// of Computer Programming, 5.2.2, algorithm M), which compares the same
    /// pairs in the same order whatever the numbers are.
    static func sort(_ x: inout [UInt32]) {
        let count = x.count
        guard count > 1 else { return }
        var top = 1
        while top < count - top {
            top += top
        }
        x.withUnsafeMutableBufferPointer { buffer in
            let x = buffer.baseAddress!
            var p = top
            while p > 0 {
                var q = top
                var r = 0
                var d = p
                while true {
                    var i = 0
                    while i < count - d {
                        if i & p == r {
                            let a = x[i]
                            let b = x[i + d]
                            let outOfOrder = 0 &- UInt32(truncatingIfNeeded: (UInt64(b) &- UInt64(a)) >> 63)
                            let exchange = outOfOrder & (a ^ b)
                            x[i] = a ^ exchange
                            x[i + d] = b ^ exchange
                        }
                        i &+= 1
                    }
                    if q == p { break }
                    d = q - p
                    q >>= 1
                    r = p
                }
                p >>= 1
            }
        }
    }
}

// MARK: Random polynomials

extension SNTRUP761 {
    /// Small_random.
    private static func smallRandom<Generator: RandomNumberGenerator>(using generator: inout Generator) -> [Int8] {
        (0..<self.p).map { _ in
            Int8(truncatingIfNeeded: (((generator.next() as UInt32) & 0x3fff_ffff) &* 3) >> 30) &- 1
        }
    }

    /// Short_random: w random numbers marked to become 1 or -1 and the rest
    /// marked to become 0, the marks in the low two bits; sorting shuffles
    /// them.
    private static func shortRandom<Generator: RandomNumberGenerator>(using generator: inout Generator) -> [Int8] {
        var list = (0..<self.p).map { index in
            let random: UInt32 = generator.next()
            return index < self.w ? random & ~1 : (random & ~2) | 1
        }
        self.sort(&list)
        return list.map { Int8(truncatingIfNeeded: $0 & 3) &- 1 }
    }
}

// MARK: Polynomials

extension SNTRUP761 {
    /// f·g before its coefficients are reduced: each is under 3·p times the
    /// largest product of two coefficients.
    private static func product(_ f: [Int32], _ g: [Int32]) -> [Int32] {
        let p = self.p
        var fg = [Int32](repeating: 0, count: 2 * p - 1)
        f.withUnsafeBufferPointer { f in
            g.withUnsafeBufferPointer { g in
                fg.withUnsafeMutableBufferPointer { fg in
                    let f = f.baseAddress!
                    let g = g.baseAddress!
                    let fg = fg.baseAddress!
                    var i = 0
                    while i < p {
                        let coefficient = f[i]
                        let row = fg + i
                        var j = 0
                        while j < p {
                            row[j] &+= coefficient &* g[j]
                            j &+= 1
                        }
                        i &+= 1
                    }
                    // x^p is x + 1.
                    i = 2 * p - 2
                    while i >= p {
                        fg[i - p] &+= fg[i]
                        fg[i - p + 1] &+= fg[i]
                        i &-= 1
                    }
                }
            }
        }
        fg.removeLast(p - 1)
        return fg
    }

    /// Rq_mult_small: f·g in R/q, g small.
    private static func rqMultSmall(_ f: [Int16], _ g: [Int8]) -> [Int16] {
        self.product(f.map { Int32($0) }, g.map { Int32($0) }).map { self.fqFreeze($0) }
    }

    /// R3_mult: f·g in R/3.
    private static func r3Mult(_ f: [Int8], _ g: [Int8]) -> [Int8] {
        self.product(f.map { Int32($0) }, g.map { Int32($0) }).map { self.f3Freeze($0) }
    }

    /// R3_recip: 1/input in R/3, and 0 if it has one or -1 if it has none.
    ///
    /// This and the next are the same division, of x^p - x - 1 by the
    /// polynomial, a fixed number of steps long.
    private static func r3Recip(_ input: [Int8]) -> (inverse: [Int8], noInverse: Int32) {
        let p = self.p
        var f = [Int8](repeating: 0, count: p + 1)
        var g = [Int8](repeating: 0, count: p + 1)
        var v = [Int8](repeating: 0, count: p + 1)
        var r = [Int8](repeating: 0, count: p + 1)
        r[0] = 1
        f[0] = 1
        f[p - 1] = -1
        f[p] = -1
        for index in 0..<p {
            g[p - 1 - index] = input[index]
        }
        var delta: Int32 = 1

        f.withUnsafeMutableBufferPointer { f in
            g.withUnsafeMutableBufferPointer { g in
                v.withUnsafeMutableBufferPointer { v in
                    r.withUnsafeMutableBufferPointer { r in
                        let f = f.baseAddress!
                        let g = g.baseAddress!
                        let v = v.baseAddress!
                        let r = r.baseAddress!
                        var step = 0
                        while step < 2 * p - 1 {
                            var i = p
                            while i > 0 {
                                v[i] = v[i - 1]
                                i &-= 1
                            }
                            v[0] = 0

                            let sign = Int32(0 &- g[0] &* f[0])
                            let swap = ((0 &- delta) >> 31) & self.nonzeroMask(Int32(g[0]))
                            delta ^= swap & (delta ^ (0 &- delta))
                            delta &+= 1
                            let swapped = Int8(truncatingIfNeeded: swap)

                            i = 0
                            while i <= p {
                                var exchange = swapped & (f[i] ^ g[i])
                                f[i] ^= exchange
                                g[i] ^= exchange
                                exchange = swapped & (v[i] ^ r[i])
                                v[i] ^= exchange
                                r[i] ^= exchange
                                g[i] = self.f3Freeze(Int32(g[i]) &+ sign &* Int32(f[i]))
                                r[i] = self.f3Freeze(Int32(r[i]) &+ sign &* Int32(v[i]))
                                i &+= 1
                            }

                            i = 0
                            while i < p {
                                g[i] = g[i + 1]
                                i &+= 1
                            }
                            g[p] = 0
                            step &+= 1
                        }
                    }
                }
            }
        }

        let sign = f[0]
        return ((0..<p).map { sign &* v[p - 1 - $0] }, self.nonzeroMask(delta))
    }

    /// Rq_recip3: 1/(3·input) in R/q. A short polynomial always has one.
    private static func rqRecip3(_ input: [Int8]) -> [Int16] {
        let p = self.p
        var f = [Int16](repeating: 0, count: p + 1)
        var g = [Int16](repeating: 0, count: p + 1)
        var v = [Int16](repeating: 0, count: p + 1)
        var r = [Int16](repeating: 0, count: p + 1)
        r[0] = self.fqRecip(3)
        f[0] = 1
        f[p - 1] = -1
        f[p] = -1
        for index in 0..<p {
            g[p - 1 - index] = Int16(input[index])
        }
        var delta: Int32 = 1

        f.withUnsafeMutableBufferPointer { f in
            g.withUnsafeMutableBufferPointer { g in
                v.withUnsafeMutableBufferPointer { v in
                    r.withUnsafeMutableBufferPointer { r in
                        let f = f.baseAddress!
                        let g = g.baseAddress!
                        let v = v.baseAddress!
                        let r = r.baseAddress!
                        var step = 0
                        while step < 2 * p - 1 {
                            var i = p
                            while i > 0 {
                                v[i] = v[i - 1]
                                i &-= 1
                            }
                            v[0] = 0

                            let swap = ((0 &- delta) >> 31) & self.nonzeroMask(Int32(g[0]))
                            delta ^= swap & (delta ^ (0 &- delta))
                            delta &+= 1
                            let swapped = Int16(truncatingIfNeeded: swap)
                            // What f and g begin with once they are swapped.
                            let exchange = swapped & (f[0] ^ g[0])
                            let f0 = Int32(f[0] ^ exchange)
                            let g0 = Int32(g[0] ^ exchange)

                            i = 0
                            while i <= p {
                                var exchange = swapped & (f[i] ^ g[i])
                                f[i] ^= exchange
                                g[i] ^= exchange
                                exchange = swapped & (v[i] ^ r[i])
                                v[i] ^= exchange
                                r[i] ^= exchange
                                g[i] = self.fqFreeze(f0 &* Int32(g[i]) &- g0 &* Int32(f[i]))
                                r[i] = self.fqFreeze(f0 &* Int32(r[i]) &- g0 &* Int32(v[i]))
                                i &+= 1
                            }

                            i = 0
                            while i < p {
                                g[i] = g[i + 1]
                                i &+= 1
                            }
                            g[p] = 0
                            step &+= 1
                        }
                    }
                }
            }
        }

        let scale = Int32(self.fqRecip(f[0]))
        return (0..<p).map { self.fqFreeze(scale &* Int32(v[p - 1 - $0])) }
    }
}

// MARK: Polynomials as bytes

extension SNTRUP761 {
    /// Small_encode: each coefficient plus one, two bits each.
    private static func smallEncode(_ f: [Int8]) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: self.smallByteCount)
        for (index, coefficient) in f.enumerated() {
            bytes[index / 4] |= UInt8(truncatingIfNeeded: coefficient &+ 1) << (2 * (index % 4))
        }
        return bytes
    }

    /// Small_decode.
    private static func smallDecode(_ bytes: ArraySlice<UInt8>) -> [Int8] {
        let bytes = Array(bytes)
        return (0..<self.p).map { index in
            Int8(truncatingIfNeeded: (bytes[index / 4] >> (2 * (index % 4))) & 3) &- 1
        }
    }

    /// Rq_encode.
    private static func rqEncode(_ r: [Int16]) -> [UInt8] {
        self.encode(r.map { UInt16(truncatingIfNeeded: Int32($0) &+ self.q12) }, limits: self.rqLimits)
    }

    /// Rq_decode.
    private static func rqDecode(_ bytes: [UInt8]) -> [Int16] {
        self.decode(bytes[...], limits: self.rqLimits).map { Int16(truncatingIfNeeded: Int32($0) &- self.q12) }
    }

    /// Rounded_encode: the coefficients are multiples of 3, so a third of
    /// each is kept.
    private static func roundedEncode(_ r: [Int16]) -> [UInt8] {
        self.encode(
            r.map { UInt16(truncatingIfNeeded: ((Int32($0) &+ self.q12) &* 10923) >> 15) },
            limits: self.roundedLimits
        )
    }

    /// Rounded_decode.
    private static func roundedDecode(_ bytes: ArraySlice<UInt8>) -> [Int16] {
        self.decode(bytes, limits: self.roundedLimits).map {
            Int16(truncatingIfNeeded: Int32($0) &* 3 &- self.q12)
        }
    }

    private static let rqLimits = [UInt16](repeating: UInt16(q), count: p)
    private static let roundedLimits = [UInt16](repeating: UInt16((q + 2) / 3), count: p)

    /// Encode: numbers, each under its limit, packed into as few bytes as
    /// the limits allow, by joining them in pairs until one is left. Which
    /// bytes are written when depends on the limits alone.
    private static func encode(_ values: [UInt16], limits: [UInt16]) -> [UInt8] {
        var values = values
        var limits = limits
        var bytes: [UInt8] = []
        while values.count > 1 {
            var joined: [UInt16] = []
            var joinedLimits: [UInt16] = []
            var index = 0
            while index + 1 < values.count {
                let low = UInt32(limits[index])
                var value = UInt32(values[index]) &+ UInt32(values[index + 1]) &* low
                var limit = UInt32(limits[index + 1]) &* low
                while limit >= 16384 {
                    bytes.append(UInt8(truncatingIfNeeded: value))
                    value >>= 8
                    limit = (limit &+ 255) >> 8
                }
                joined.append(UInt16(truncatingIfNeeded: value))
                joinedLimits.append(UInt16(truncatingIfNeeded: limit))
                index += 2
            }
            if index < values.count {
                joined.append(values[index])
                joinedLimits.append(limits[index])
            }
            values = joined
            limits = joinedLimits
        }
        var value = values[0]
        var limit = limits[0]
        while limit > 1 {
            bytes.append(UInt8(truncatingIfNeeded: value))
            value >>= 8
            limit = (limit &+ 255) >> 8
        }
        return bytes
    }

    /// Decode: the numbers Encode packed. Bytes that Encode could not have
    /// written give numbers under their limits all the same.
    private static func decode(_ bytes: ArraySlice<UInt8>, limits: [UInt16]) -> [UInt16] {
        var next = bytes.startIndex
        if limits.count == 1 {
            if limits[0] == 1 {
                return [0]
            } else if limits[0] <= 256 {
                return [self.divmod(UInt32(bytes[next]), limits[0]).remainder]
            } else {
                return [self.divmod(UInt32(bytes[next]) &+ UInt32(bytes[next + 1]) << 8, limits[0]).remainder]
            }
        }

        // What Encode wrote out of each pair, and how much it stands for.
        var bottoms: [UInt32] = []
        var scales: [UInt32] = []
        var joinedLimits: [UInt16] = []
        var index = 0
        while index + 1 < limits.count {
            let limit = UInt32(limits[index]) &* UInt32(limits[index + 1])
            if limit > 256 * 16383 {
                scales.append(256 * 256)
                bottoms.append(UInt32(bytes[next]) &+ 256 &* UInt32(bytes[next + 1]))
                next += 2
                joinedLimits.append(UInt16(truncatingIfNeeded: (((limit &+ 255) >> 8) &+ 255) >> 8))
            } else if limit >= 16384 {
                scales.append(256)
                bottoms.append(UInt32(bytes[next]))
                next += 1
                joinedLimits.append(UInt16(truncatingIfNeeded: (limit &+ 255) >> 8))
            } else {
                scales.append(1)
                bottoms.append(0)
                joinedLimits.append(UInt16(truncatingIfNeeded: limit))
            }
            index += 2
        }
        if index < limits.count {
            joinedLimits.append(limits[index])
        }
        let joined = self.decode(bytes[next...], limits: joinedLimits)

        var values: [UInt16] = []
        values.reserveCapacity(limits.count)
        index = 0
        while index + 1 < limits.count {
            let value = bottoms[index / 2] &+ scales[index / 2] &* UInt32(joined[index / 2])
            let (high, low) = self.divmod(value, limits[index])
            values.append(low)
            values.append(self.divmod(high, limits[index + 1]).remainder)
            index += 2
        }
        if index < limits.count {
            values.append(joined[index / 2])
        }
        return values
    }
}

// MARK: The key exchange

/// `sntrup761x25519-sha512` (RFC 9941): Streamlined NTRU Prime sntrup761
/// with X25519. OpenSSH had it first under a name of its own, the only one
/// its older servers know it by; the RFC has both announced.
enum SNTRUP761X25519SHA512: HybridKeyExchangeMethod {
    typealias Hasher = SHA512

    static let keyExchangeAlgorithmNames: [Substring] = [
        "sntrup761x25519-sha512", "sntrup761x25519-sha512@openssh.com",
    ]
    static let publicKeyByteCount = SNTRUP761.publicKeyByteCount
    static let ciphertextByteCount = SNTRUP761.ciphertextByteCount

    static func generatePrivateKey() -> SNTRUP761.PrivateKey {
        SNTRUP761.PrivateKey()
    }

    static func publicKey(of privateKey: SNTRUP761.PrivateKey) -> [UInt8] {
        privateKey.publicKey
    }

    static func encapsulate(publicKey: [UInt8]) throws -> (sharedSecret: SymmetricKey, ciphertext: [UInt8]) {
        try SNTRUP761.encapsulate(publicKey: publicKey)
    }

    static func decapsulate(_ ciphertext: [UInt8], with privateKey: SNTRUP761.PrivateKey) throws -> SymmetricKey {
        try privateKey.decapsulate(ciphertext)
    }
}
