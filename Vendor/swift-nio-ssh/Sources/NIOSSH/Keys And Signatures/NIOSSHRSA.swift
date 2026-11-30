//===----------------------------------------------------------------------===//
//
// This file is not part of the SwiftNIO open source project. It was added to
// this copy of swift-nio-ssh for Wye, and is licensed under the same Apache
// License v2.0. See README.md beside the package for what was changed.
//
// SPDX-License-Identifier: Apache-2.0
//
//===----------------------------------------------------------------------===//

import Foundation
import NIOCore
import Security

/// RSA keys and signatures (RFC 4253 §6.6 and RFC 8332).
///
/// The arithmetic is the Security framework's, which is to say corecrypto's:
/// nothing here computes with a key. Only the SHA-2 signature schemes are
/// spoken, `rsa-sha2-256` and `rsa-sha2-512`; the SHA-1 one that shares the
/// key format's name, `ssh-rsa`, is refused.

/// The hash an RSA signature was made over.
enum RSASignatureAlgorithm: Sendable, Hashable {
    case sha256
    case sha512

    static let sha256Name = "rsa-sha2-256".utf8
    static let sha512Name = "rsa-sha2-512".utf8

    /// The scheme a signature is made with when there is a choice.
    static let preferred = RSASignatureAlgorithm.sha512

    init?<Bytes: Collection>(name: Bytes) where Bytes.Element == UInt8 {
        if name.elementsEqual(Self.sha512Name) {
            self = .sha512
        } else if name.elementsEqual(Self.sha256Name) {
            self = .sha256
        } else {
            return nil
        }
    }

    var name: String.UTF8View {
        switch self {
        case .sha256: return Self.sha256Name
        case .sha512: return Self.sha512Name
        }
    }

    fileprivate var secKeyAlgorithm: SecKeyAlgorithm {
        switch self {
        case .sha256: return .rsaSignatureMessagePKCS1v15SHA256
        case .sha512: return .rsaSignatureMessagePKCS1v15SHA512
        }
    }
}

/// An RSA public key: the exponent and the modulus, as unsigned big-endian
/// numbers without leading zeros.
struct RSAPublicKey: Sendable, Hashable {
    /// The prefix of an RSA public key. The signature algorithms have other names.
    static let keyPrefix = "ssh-rsa".utf8

    /// Keys shorter than this are refused, as SP 800-131A has it.
    static let minimumModulusBits = 2048

    let exponent: Data
    let modulus: Data

    init<E: Collection, N: Collection>(exponent: E, modulus: N) throws
    where E.Element == UInt8, N.Element == UInt8 {
        self.exponent = Data(exponent.drop(while: { $0 == 0 }))
        self.modulus = Data(modulus.drop(while: { $0 == 0 }))
        guard !self.exponent.isEmpty, self.modulusBits >= Self.minimumModulusBits, self.modulusBits <= 16384 else {
            throw NIOSSHError.invalidKeySize
        }
    }

    var modulusBits: Int {
        guard let first = self.modulus.first else { return 0 }
        return self.modulus.count * 8 - first.leadingZeroBitCount
    }

    /// PKCS #1's `RSAPublicKey`, the form the Security framework takes.
    fileprivate var pkcs1: Data {
        DER.sequence(DER.integer(self.modulus) + DER.integer(self.exponent))
    }

    fileprivate init(pkcs1: Data) throws {
        var reader = DER.Reader(pkcs1)
        var body = DER.Reader(try reader.read(tag: 0x30))
        let modulus = try body.read(tag: 0x02)
        let exponent = try body.read(tag: 0x02)
        try self.init(exponent: exponent, modulus: modulus)
    }

    func isValidSignature(_ signature: Data, algorithm: RSASignatureAlgorithm, for message: Data) -> Bool {
        let attributes: [CFString: Any] = [
            kSecAttrKeyType: kSecAttrKeyTypeRSA,
            kSecAttrKeyClass: kSecAttrKeyClassPublic,
        ]
        guard let key = SecKeyCreateWithData(self.pkcs1 as CFData, attributes as CFDictionary, nil) else {
            return false
        }
        // A signature is as long as the modulus, but some servers leave out
        // its leading zeros (RFC 8332 §3 asks verifiers to allow for that).
        let length = self.modulus.count
        guard signature.count <= length else { return false }
        let padded = Data(repeating: 0, count: length - signature.count) + signature
        return SecKeyVerifySignature(key, algorithm.secKeyAlgorithm, message as CFData, padded as CFData, nil)
    }
}

/// An RSA private key held by the Security framework.
struct RSAPrivateKey: @unchecked Sendable {
    // `SecKey` is immutable and safe to use from any thread.
    let key: SecKey
    let publicKey: RSAPublicKey

    init(_ key: SecKey) throws {
        guard let publicKey = SecKeyCopyPublicKey(key),
            let representation = SecKeyCopyExternalRepresentation(publicKey, nil)
        else {
            throw NIOSSHError.invalidKeySize
        }
        self.key = key
        self.publicKey = try RSAPublicKey(pkcs1: representation as Data)
    }

    func signature(for message: Data, algorithm: RSASignatureAlgorithm = .preferred) throws -> NIOSSHSignature {
        var error: Unmanaged<CFError>?
        guard let bytes = SecKeyCreateSignature(self.key, algorithm.secKeyAlgorithm, message as CFData, &error)
        else {
            throw error!.takeRetainedValue() as Error
        }
        return NIOSSHSignature(backingSignature: .rsa(algorithm, bytes as Data))
    }
}

extension NIOSSHPrivateKey {
    /// An RSA key, as the Security framework holds it: one made with
    /// `SecKeyCreateWithData` or `SecKeyCreateRandomKey`, or one in a keychain.
    ///
    /// Signatures are made with `rsa-sha2-512`. Keys of fewer than 2048 bits
    /// are refused.
    public init(rsaKey key: SecKey) throws {
        self.init(rsa: try RSAPrivateKey(key))
    }
}

extension NIOSSHSignature {
    /// The name of the RSA scheme the signature was made with, if it is one.
    var rsaAlgorithm: RSASignatureAlgorithm? {
        if case .rsa(let algorithm, _) = self.backingSignature { return algorithm }
        return nil
    }
}

extension NIOSSHPublicKey {
    /// The names a host with this key can negotiate it under: the key's own
    /// prefix, except for RSA, which is negotiated by signature scheme.
    func isHostKey(forAlgorithm algorithm: Substring) -> Bool {
        if case .rsa = self.backingKey {
            return RSASignatureAlgorithm(name: algorithm.utf8) != nil
        }
        return self.keyPrefix.elementsEqual(algorithm.utf8)
    }

    /// What "public key algorithm name" is in a user authentication request
    /// for this key: again the key's prefix, except for RSA.
    func userAuthAlgorithmName(signedWith signature: NIOSSHSignature? = nil) -> String.UTF8View {
        if case .rsa = self.backingKey {
            return (signature?.rsaAlgorithm ?? .preferred).name
        }
        return self.keyPrefix
    }

    /// Whether `name` is an algorithm name a user authentication message may
    /// give for this key.
    func isUserAuthAlgorithm<Bytes: Collection>(_ name: Bytes) -> Bool where Bytes.Element == UInt8 {
        if case .rsa = self.backingKey {
            return RSASignatureAlgorithm(name: name) != nil
        }
        return self.keyPrefix.elementsEqual(name)
    }
}

extension ByteBuffer {
    /// The key format is `mpint e` followed by `mpint n`.
    mutating func writeRSAPublicKey(_ key: RSAPublicKey) -> Int {
        var writtenBytes = 0
        writtenBytes += self.writePositiveMPInt(key.exponent)
        writtenBytes += self.writePositiveMPInt(key.modulus)
        return writtenBytes
    }

    /// Does not return the reader index on failure: the caller rewinds.
    mutating func readRSAPublicKey() throws -> NIOSSHPublicKey? {
        guard let exponent = self.readSSHString(), let modulus = self.readSSHString() else {
            return nil
        }
        // An mpint with its top bit set would be negative.
        for number in [exponent, modulus] {
            guard let first = number.readableBytesView.first, first & 0x80 == 0 else {
                throw NIOSSHError.invalidKeySize
            }
        }
        let key = try RSAPublicKey(exponent: exponent.readableBytesView, modulus: modulus.readableBytesView)
        return NIOSSHPublicKey(backingKey: .rsa(key))
    }

    /// The signature format is the scheme's name, then the signature as a string.
    mutating func writeRSASignature(_ algorithm: RSASignatureAlgorithm, _ bytes: Data) -> Int {
        var writtenBytes = self.writeSSHString(algorithm.name)
        writtenBytes += self.writeSSHString(bytes)
        return writtenBytes
    }

    /// Does not return the reader index on failure: the caller rewinds.
    mutating func readRSASignature(_ algorithm: RSASignatureAlgorithm) -> NIOSSHSignature? {
        guard let bytes = self.readSSHString() else {
            return nil
        }
        return NIOSSHSignature(backingSignature: .rsa(algorithm, Data(bytes.readableBytesView)))
    }
}

/// The little of DER that PKCS #1's `RSAPublicKey` takes.
private enum DER {
    static func element(_ tag: UInt8, _ content: Data) -> Data {
        var data = Data([tag])
        if content.count < 0x80 {
            data.append(UInt8(content.count))
        } else {
            let length = withUnsafeBytes(of: UInt32(content.count).bigEndian) { Data($0) }.drop(while: { $0 == 0 })
            data.append(0x80 | UInt8(length.count))
            data.append(length)
        }
        return data + content
    }

    static func sequence(_ content: Data) -> Data {
        self.element(0x30, content)
    }

    /// A positive number: a zero in front when the top bit is set.
    static func integer(_ magnitude: Data) -> Data {
        let trimmed = magnitude.drop(while: { $0 == 0 })
        guard let first = trimmed.first else { return self.element(0x02, Data([0])) }
        return self.element(0x02, first & 0x80 != 0 ? Data([0]) + trimmed : Data(trimmed))
    }

    struct Reader {
        private var bytes: Data

        init(_ data: Data) {
            self.bytes = Data(data)
        }

        mutating func read(tag: UInt8) throws -> Data {
            guard self.bytes.count >= 2, self.bytes.removeFirst() == tag else { throw NIOSSHError.invalidKeySize }
            var length = Int(self.bytes.removeFirst())
            if length & 0x80 != 0 {
                let count = length & 0x7F
                guard count >= 1, count <= 3, self.bytes.count >= count else { throw NIOSSHError.invalidKeySize }
                length = self.bytes.prefix(count).reduce(0) { $0 << 8 | Int($1) }
                self.bytes.removeFirst(count)
            }
            guard self.bytes.count >= length else { throw NIOSSHError.invalidKeySize }
            defer { self.bytes.removeFirst(length) }
            return Data(self.bytes.prefix(length))
        }
    }
}
