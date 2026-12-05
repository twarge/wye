//===----------------------------------------------------------------------===//
//
// Added for Wye: this file is not part of SwiftNIO SSH. See README.md beside
// the package. It is under the package's licence, Apache License v2.0.
//
// SPDX-License-Identifier: Apache-2.0
//
//===----------------------------------------------------------------------===//

import Crypto
import NIOCore
import NIOFoundationCompat

#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

/// The post-quantum half of a hybrid key exchange: a key encapsulation
/// mechanism, with the names the exchange goes by and the hash it uses.
protocol HybridKeyExchangeMethod {
    associatedtype Hasher: HashFunction
    associatedtype PrivateKey

    static var keyExchangeAlgorithmNames: [Substring] { get }
    static var publicKeyByteCount: Int { get }
    static var ciphertextByteCount: Int { get }

    static func generatePrivateKey() throws -> PrivateKey
    static func publicKey(of privateKey: PrivateKey) -> [UInt8]

    /// A ciphertext only the holder of the public key's private key can
    /// open, and the secret it holds. Throws if the bytes are no public key.
    static func encapsulate(publicKey: [UInt8]) throws -> (sharedSecret: SymmetricKey, ciphertext: [UInt8])

    static func decapsulate(_ ciphertext: [UInt8], with privateKey: PrivateKey) throws -> SymmetricKey
}

/// `mlkem768x25519-sha256` (RFC 10042): ML-KEM-768 (FIPS 203), which is
/// CryptoKit's, with X25519.
enum MLKEM768X25519SHA256: HybridKeyExchangeMethod {
    typealias Hasher = SHA256

    static let keyExchangeAlgorithmNames: [Substring] = ["mlkem768x25519-sha256"]
    static let publicKeyByteCount = 1184
    static let ciphertextByteCount = 1088

    static func generatePrivateKey() throws -> MLKEM768.PrivateKey {
        try MLKEM768.PrivateKey.generate()
    }

    static func publicKey(of privateKey: MLKEM768.PrivateKey) -> [UInt8] {
        Array(privateKey.publicKey.rawRepresentation)
    }

    static func encapsulate(publicKey: [UInt8]) throws -> (sharedSecret: SymmetricKey, ciphertext: [UInt8]) {
        // A key of the right length whose numbers are out of range, which
        // FIPS 203 §7.2 has a server turn away, is refused in encapsulating.
        let result = try MLKEM768.PublicKey(rawRepresentation: publicKey).encapsulate()
        return (result.sharedSecret, Array(result.encapsulated))
    }

    static func decapsulate(_ ciphertext: [UInt8], with privateKey: MLKEM768.PrivateKey) throws -> SymmetricKey {
        try privateKey.decapsulate(ciphertext)
    }
}

/// A key exchange that is two at once, a post-quantum key encapsulation and
/// X25519, so that the keys are safe unless both are broken: one recorded
/// today cannot be opened later by a quantum computer, as X25519's alone
/// could, and a flaw found in the newer mechanism leaves X25519's strength.
///
/// On the wire it is the elliptic curve exchange's two messages with more in
/// them. The client sends its public key for the mechanism followed by its
/// X25519 public key; the server answers with a ciphertext for the first
/// followed by its own X25519 public key. The secret K is the hash of the
/// mechanism's secret followed by X25519's, and where the elliptic curve
/// exchange hashes its secret as a number, this hashes K as a string, both
/// in the exchange hash and in making the keys.
struct HybridKeyExchange<Method: HybridKeyExchangeMethod>: EllipticCurveKeyExchangeProtocol {
    private var previousSessionIdentifier: ByteBuffer?
    private var ourRole: SSHConnectionRole
    private var ourCurveKey: Curve25519.KeyAgreement.PrivateKey
    /// A client's alone: a server has no key of its own for the mechanism.
    private var ourPrivateKey: Method.PrivateKey?

    private static var curveKeyByteCount: Int { 32 }

    init(ourRole: SSHConnectionRole, previousSessionIdentifier: ByteBuffer?) throws {
        self.ourRole = ourRole
        self.previousSessionIdentifier = previousSessionIdentifier
        self.ourCurveKey = Curve25519.KeyAgreement.PrivateKey()
        self.ourPrivateKey = ourRole.isClient ? try Method.generatePrivateKey() : nil
    }

    static var keyExchangeAlgorithmNames: [Substring] {
        Method.keyExchangeAlgorithmNames
    }

    func initiateKeyExchangeClientSide(allocator: ByteBufferAllocator) -> SSHMessage.KeyExchangeECDHInitMessage {
        precondition(self.ourRole.isClient, "Only clients may initiate the client side key exchange!")
        return .init(publicKey: self.clientPublicKeys(allocator: allocator))
    }

    mutating func completeKeyExchangeServerSide(
        clientKeyExchangeMessage message: SSHMessage.KeyExchangeECDHInitMessage,
        serverHostKey: NIOSSHPrivateKey,
        initialExchangeBytes: inout ByteBuffer,
        allocator: ByteBufferAllocator,
        expectedKeySizes: ExpectedKeySizes
    ) throws -> (KeyExchangeResult, SSHMessage.KeyExchangeECDHReplyMessage) {
        precondition(self.ourRole.isServer, "Only servers may receive a client key exchange packet!")

        var theirKeys = message.publicKey
        guard theirKeys.readableBytes == Method.publicKeyByteCount + Self.curveKeyByteCount,
            let theirPublicKey = theirKeys.readBytes(length: Method.publicKeyByteCount)
        else {
            throw Self.wrongLength("client's public keys")
        }
        let theirCurveKey = try Curve25519.KeyAgreement.PublicKey(buffer: theirKeys)
        let encapsulated = try Method.encapsulate(publicKey: theirPublicKey)

        var reply = allocator.buffer(capacity: Method.ciphertextByteCount + Self.curveKeyByteCount)
        reply.writeBytes(encapsulated.ciphertext)
        self.ourCurveKey.publicKey.write(to: &reply)

        let (result, exchangeHash) = try self.finalizeKeyExchange(
            encapsulatedSecret: encapsulated.sharedSecret,
            theirCurveKey: theirCurveKey,
            clientPublicKeys: message.publicKey,
            serverReply: reply,
            serverHostKey: serverHostKey.publicKey,
            initialExchangeBytes: &initialExchangeBytes,
            allocator: allocator,
            expectedKeySizes: expectedKeySizes
        )
        let responseMessage = SSHMessage.KeyExchangeECDHReplyMessage(
            hostKey: serverHostKey.publicKey,
            publicKey: reply,
            signature: try serverHostKey.sign(digest: exchangeHash)
        )
        return (result, responseMessage)
    }

    mutating func receiveServerKeyExchangePayload(
        serverKeyExchangeMessage message: SSHMessage.KeyExchangeECDHReplyMessage,
        initialExchangeBytes: inout ByteBuffer,
        allocator: ByteBufferAllocator,
        expectedKeySizes: ExpectedKeySizes
    ) throws -> KeyExchangeResult {
        precondition(self.ourRole.isClient, "Only clients may receive a server key exchange packet!")
        guard let ourPrivateKey = self.ourPrivateKey else {
            preconditionFailure("A client makes its key when it is made.")
        }

        var theirReply = message.publicKey
        guard theirReply.readableBytes == Method.ciphertextByteCount + Self.curveKeyByteCount,
            let ciphertext = theirReply.readBytes(length: Method.ciphertextByteCount)
        else {
            throw Self.wrongLength("server's reply")
        }
        let theirCurveKey = try Curve25519.KeyAgreement.PublicKey(buffer: theirReply)

        let (result, exchangeHash) = try self.finalizeKeyExchange(
            encapsulatedSecret: try Method.decapsulate(ciphertext, with: ourPrivateKey),
            theirCurveKey: theirCurveKey,
            clientPublicKeys: self.clientPublicKeys(allocator: allocator),
            serverReply: message.publicKey,
            serverHostKey: message.hostKey,
            initialExchangeBytes: &initialExchangeBytes,
            allocator: allocator,
            expectedKeySizes: expectedKeySizes
        )
        guard message.hostKey.isValidSignature(message.signature, for: exchangeHash) else {
            throw NIOSSHError.invalidExchangeHashSignature
        }
        return result
    }

    /// What a client sends: its public key for the mechanism, then its
    /// X25519 public key.
    private func clientPublicKeys(allocator: ByteBufferAllocator) -> ByteBuffer {
        guard let ourPrivateKey = self.ourPrivateKey else {
            preconditionFailure("Only a client has public keys to send.")
        }
        var buffer = allocator.buffer(capacity: Method.publicKeyByteCount + Self.curveKeyByteCount)
        buffer.writeBytes(Method.publicKey(of: ourPrivateKey))
        self.ourCurveKey.publicKey.write(to: &buffer)
        return buffer
    }

    private static func wrongLength(_ what: String) -> NIOSSHError {
        NIOSSHError.protocolViolation(
            protocolName: "key exchange",
            violation: "The \(what) for \(Method.keyExchangeAlgorithmNames[0]) are not of the length it has."
        )
    }

    private func finalizeKeyExchange(
        encapsulatedSecret: SymmetricKey,
        theirCurveKey: Curve25519.KeyAgreement.PublicKey,
        clientPublicKeys: ByteBuffer,
        serverReply: ByteBuffer,
        serverHostKey: NIOSSHPublicKey,
        initialExchangeBytes: inout ByteBuffer,
        allocator: ByteBufferAllocator,
        expectedKeySizes: ExpectedKeySizes
    ) throws -> (result: KeyExchangeResult, exchangeHash: Method.Hasher.Digest) {
        // This refuses a key that would give the all-zero secret, as RFC 8731 requires.
        let curveSecret = try self.ourCurveKey.generatedSharedSecret(with: theirCurveKey)

        // K: the mechanism's secret, then X25519's, hashed.
        var secretHasher = Method.Hasher()
        encapsulatedSecret.withUnsafeBytes { secretHasher.update(bufferPointer: $0) }
        curveSecret.withUnsafeBytes { secretHasher.update(bufferPointer: $0) }
        let secret = secretHasher.finalize()

        // The exchange hash. The state machine gave us the two version
        // strings and the two key exchange init messages; what follows them
        // is the host key, what the client sent, what the server sent, and K.
        initialExchangeBytes.writeCompositeSSHString {
            $0.writeSSHHostKey(serverHostKey)
        }
        initialExchangeBytes.writeSSHString(clientPublicKeys.readableBytesView)
        initialExchangeBytes.writeSSHString(serverReply.readableBytesView)

        var exchangeHasher = Method.Hasher()
        exchangeHasher.update(data: initialExchangeBytes.readableBytesView)
        exchangeHasher.updateAsSSHString(secret)
        let exchangeHash = exchangeHasher.finalize()

        // The first exchange hash of a connection is its session identifier from then on.
        let sessionID: ByteBuffer
        if let previousSessionIdentifier = self.previousSessionIdentifier {
            sessionID = previousSessionIdentifier
        } else {
            var hashBytes = allocator.buffer(capacity: Method.Hasher.Digest.byteCount)
            hashBytes.writeContiguousBytes(exchangeHash)
            sessionID = hashBytes
        }

        // The keys (RFC 4253 §7.2): each is HASH(K || H || a letter ||
        // session identifier), A to F.
        var keyHasher = Method.Hasher()
        keyHasher.updateAsSSHString(secret)
        exchangeHash.withUnsafeBytes { keyHasher.update(bufferPointer: $0) }

        func key(_ letter: Unicode.Scalar, byteCount: Int) -> [UInt8] {
            var hasher = keyHasher
            withUnsafeBytes(of: UInt8(ascii: letter)) { hasher.update(bufferPointer: $0) }
            hasher.update(data: sessionID.readableBytesView)
            var key = Array(hasher.finalize())
            // A key longer than the hash is the hash, then HASH(K || H ||
            // what there is so far), until there is enough.
            while key.count < byteCount {
                var hasher = keyHasher
                hasher.update(data: key)
                key += hasher.finalize()
            }
            key.removeLast(key.count - byteCount)
            return key
        }

        let clientToServer = (
            iv: key("A", byteCount: expectedKeySizes.ivSize),
            encryptionKey: SymmetricKey(data: key("C", byteCount: expectedKeySizes.encryptionKeySize)),
            macKey: SymmetricKey(data: key("E", byteCount: expectedKeySizes.macKeySize))
        )
        let serverToClient = (
            iv: key("B", byteCount: expectedKeySizes.ivSize),
            encryptionKey: SymmetricKey(data: key("D", byteCount: expectedKeySizes.encryptionKeySize)),
            macKey: SymmetricKey(data: key("F", byteCount: expectedKeySizes.macKeySize))
        )
        let (inbound, outbound) =
            self.ourRole.isClient ? (serverToClient, clientToServer) : (clientToServer, serverToClient)

        let keys = NIOSSHSessionKeys(
            initialInboundIV: inbound.iv,
            initialOutboundIV: outbound.iv,
            inboundEncryptionKey: inbound.encryptionKey,
            outboundEncryptionKey: outbound.encryptionKey,
            inboundMACKey: inbound.macKey,
            outboundMACKey: outbound.macKey
        )
        return (KeyExchangeResult(sessionID: sessionID, keys: keys), exchangeHash)
    }
}

extension HashFunction {
    /// Hashes one of its own digests as SSH writes a string: its length in
    /// four bytes, then its bytes.
    fileprivate mutating func updateAsSSHString(_ digest: Digest) {
        withUnsafeBytes(of: UInt32(Digest.byteCount).bigEndian) { self.update(bufferPointer: $0) }
        digest.withUnsafeBytes { self.update(bufferPointer: $0) }
    }
}
