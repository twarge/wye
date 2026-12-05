import Crypto
import Foundation
@testable import NIOSSH
import Testing

/// sntrup761 and the key exchange it is half of, `sntrup761x25519-sha512`.
/// These go with SNTRUP761.swift, wherever that is: see the README of
/// Vendor/swift-nio-ssh. With the exchange among those Wye asks for,
/// SSHServerTests runs it against OpenSSH's as it does the others.
struct SNTRUP761Tests {
    private let checks = HybridKeyExchangeChecks<SNTRUP761X25519SHA512>()

    // MARK: The exchange

    @Test func bothSidesArriveAtTheSameKeys() throws {
        try checks.bothSidesArriveAtTheSameKeys(hashByteCount: 64)
    }

    @Test func keysLongerThanTheHashAreAgreedOnToo() throws {
        try checks.keysLongerThanTheHashAreAgreedOnToo()
    }

    @Test func aLaterExchangeKeepsTheSessionIdentifier() throws {
        try checks.aLaterExchangeKeepsTheSessionIdentifier()
    }

    @Test func whatIsNotTheRightLengthIsRefused() {
        checks.whatIsNotTheRightLengthIsRefused()
    }

    @Test func aChangedMessageDoesNotPassTheSignature() {
        checks.aChangedMessageDoesNotPassTheSignature()
    }

    @Test func anX25519KeyThatGivesNoSecretIsRefused() {
        checks.anX25519KeyThatGivesNoSecretIsRefused()
    }

    // MARK: The mechanism

    @Test func bothSidesHaveTheSameSecret() throws {
        var publicKeys = Set<[UInt8]>()
        for _ in 0..<4 {
            let key = SNTRUP761.PrivateKey()
            publicKeys.insert(key.publicKey)
            #expect(key.publicKey.count == SNTRUP761.publicKeyByteCount)
            let (secret, ciphertext) = try SNTRUP761.encapsulate(publicKey: key.publicKey)
            #expect(ciphertext.count == SNTRUP761.ciphertextByteCount)
            #expect(secret.bitCount == SNTRUP761.sharedSecretByteCount * 8)
            #expect(try key.decapsulate(ciphertext) == secret)
            // To the same key again is another ciphertext and another secret.
            let again = try SNTRUP761.encapsulate(publicKey: key.publicKey)
            #expect(again.ciphertext != ciphertext)
            #expect(again.sharedSecret != secret)
            #expect(try key.decapsulate(again.ciphertext) == again.sharedSecret)
        }
        #expect(publicKeys.count == 4)
    }

    /// A ciphertext that is not one made for the key gives a secret all the
    /// same, so that nothing shows it was not: another one, and the same one
    /// each time.
    @Test func aCiphertextNotItsOwnGivesAnotherSecret() throws {
        let key = SNTRUP761.PrivateKey()
        let (secret, ciphertext) = try SNTRUP761.encapsulate(publicKey: key.publicKey)
        for position in [0, 1, 503, 1006, 1007, 1038] {
            var changed = ciphertext
            changed[position] ^= 0x20
            let other = try key.decapsulate(changed)
            #expect(other != secret)
            #expect(try key.decapsulate(changed) == other)
        }
        #expect(try SNTRUP761.PrivateKey().decapsulate(ciphertext) != secret)

        #expect(throws: SNTRUP761.InvalidLength.self) { try key.decapsulate(ciphertext.dropLast()) }
        #expect(throws: SNTRUP761.InvalidLength.self) { try key.decapsulate(ciphertext + [0]) }
        #expect(throws: SNTRUP761.InvalidLength.self) { try SNTRUP761.encapsulate(publicKey: key.publicKey.dropLast()) }
        // Any bytes of the right length are a public key.
        let anything = try SNTRUP761.encapsulate(publicKey: [UInt8](repeating: 0xff, count: SNTRUP761.publicKeyByteCount))
        #expect(anything.ciphertext.count == SNTRUP761.ciphertextByteCount)
    }

    /// The arithmetic done without dividing or branching, against the same
    /// done plainly.
    @Test func theArithmeticIsRight() {
        var generator = SystemRandomNumberGenerator()

        #expect((Int32(-16383)...16383).allSatisfy { x in
            SNTRUP761.f3Freeze(x) == Int8(((x % 3) + 4) % 3 - 1)
        })

        func modQ(_ x: Int32) -> Int16 {
            var remainder = Int64(x) % 4591
            if remainder < -2295 { remainder += 4591 }
            if remainder > 2295 { remainder -= 4591 }
            return Int16(remainder)
        }
        let edges: [Int32] = [.min, .min + 1, .max, .max - 1, 2295, 2296, -2295, -2296, 4591, -4591]
        let random = (0..<200_000).map { _ in Int32(truncatingIfNeeded: generator.next() as UInt32) }
        #expect((Array(Int32(-600_000)...600_000) + edges + random).allSatisfy { SNTRUP761.fqFreeze($0) == modQ($0) })
        #expect((Int16(-2295)...2295).allSatisfy { a in
            a == 0 || SNTRUP761.fqFreeze(Int32(a) * Int32(SNTRUP761.fqRecip(a))) == 1
        })

        #expect((UInt16(1)...16383).allSatisfy { m in
            let divisor = UInt32(m)
            let dividends = [0, divisor - 1, divisor, divisor + 1, .max, 0x8000_0000, generator.next(), generator.next()]
            return dividends.allSatisfy { x in
                let (quotient, remainder) = SNTRUP761.divmod(x, m)
                return quotient == x / divisor && UInt32(remainder) == x % divisor
            }
        })

        for count in Array(0...40) + [255, 256, 257, 760, 761, 762] {
            for few in [false, true] {
                var list = (0..<count).map { _ in few ? (generator.next() as UInt32) % 4 : generator.next() as UInt32 }
                let sorted = list.sorted()
                SNTRUP761.sort(&list)
                #expect(list == sorted)
            }
        }
    }
}
