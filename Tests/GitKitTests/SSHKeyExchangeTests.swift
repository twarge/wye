import Crypto
import Foundation
import NIOCore
@testable import NIOSSH
import Testing

/// The hybrid post-quantum key exchange from the inside. That Wye's side of
/// it agrees with OpenSSH's is in SSHServerTests; here the server's side,
/// which Wye never takes with a real client, is run against the client's,
/// and each is handed what a misbehaving peer could send.
struct SSHKeyExchangeTests {
    private let checks = HybridKeyExchangeChecks<MLKEM768X25519SHA256>()

    @Test func bothSidesArriveAtTheSameKeys() throws {
        try checks.bothSidesArriveAtTheSameKeys(hashByteCount: 32)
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

    /// FIPS 203 §7.2: the numbers in an ML-KEM key are all under 3329, and a
    /// server is to turn away one where they are not.
    @Test func anMLKEMKeyWithNumbersOutOfRangeIsRefused() {
        #expect(throws: (any Error).self) {
            try checks.exchange(clientSends: { $0.setRepeatingByte(0xff, count: 3, at: $0.readerIndex) })
        }
    }
}

/// What a hybrid key exchange has to do whichever mechanism is its
/// post-quantum half, run in memory: a client and a server, each handed
/// what the other sent.
struct HybridKeyExchangeChecks<Method: HybridKeyExchangeMethod> {
    private let allocator = ByteBufferAllocator()
    private let hostKey = NIOSSHPrivateKey(ed25519Key: .init())

    /// What each side of one exchange ended with, and how many bytes each sent.
    struct Outcome {
        var client: KeyExchangeResult
        var server: KeyExchangeResult
        var clientSent: Int
        var serverSent: Int
    }

    /// One exchange, client to server and back. What the client sends can
    /// be changed before the server sees it, and the server's answer before
    /// the client does.
    func exchange(
        sizes: ExpectedKeySizes = ExpectedKeySizes(ivSize: 12, encryptionKeySize: 32, macKeySize: 0),
        previousSessionIdentifier: ByteBuffer? = nil,
        clientSends tamperWithClient: (inout ByteBuffer) -> Void = { _ in },
        serverSends tamperWithServer: (inout ByteBuffer) -> Void = { _ in }
    ) throws -> Outcome {
        var client = try HybridKeyExchange<Method>(
            ourRole: .client(SSHClientConfiguration(userAuthDelegate: NoLogin(), serverAuthDelegate: AnyHost())),
            previousSessionIdentifier: previousSessionIdentifier
        )
        var server = try HybridKeyExchange<Method>(
            ourRole: .server(SSHServerConfiguration(hostKeys: [hostKey], userAuthDelegate: DenyAllServerAuthDelegate())),
            previousSessionIdentifier: previousSessionIdentifier
        )
        // What the state machine has gathered for the exchange hash by now,
        // the same on both sides: the versions and the opening messages.
        var clientHashed = allocator.buffer(string: "versions and key exchange init messages")
        var serverHashed = clientHashed

        var sent = client.initiateKeyExchangeClientSide(allocator: allocator)
        let clientSent = sent.publicKey.readableBytes
        tamperWithClient(&sent.publicKey)
        let (serverResult, answer) = try server.completeKeyExchangeServerSide(
            clientKeyExchangeMessage: sent, serverHostKey: hostKey, initialExchangeBytes: &serverHashed,
            allocator: allocator, expectedKeySizes: sizes
        )
        var reply = answer
        let serverSent = reply.publicKey.readableBytes
        tamperWithServer(&reply.publicKey)
        let clientResult = try client.receiveServerKeyExchangePayload(
            serverKeyExchangeMessage: reply, initialExchangeBytes: &clientHashed,
            allocator: allocator, expectedKeySizes: sizes
        )
        return Outcome(client: clientResult, server: serverResult, clientSent: clientSent, serverSent: serverSent)
    }

    private func flipBit(at index: Int) -> (inout ByteBuffer) -> Void {
        { buffer in
            let position = buffer.readerIndex + index
            buffer.setInteger(buffer.getInteger(at: position, as: UInt8.self)! ^ 0x04, at: position)
        }
    }

    /// `hashByteCount` is the length of the method's hash, which the first
    /// exchange hash, and so the session identifier, has.
    func bothSidesArriveAtTheSameKeys(hashByteCount: Int) throws {
        let outcome = try exchange()
        #expect(outcome.clientSent == Method.publicKeyByteCount + 32)
        #expect(outcome.serverSent == Method.ciphertextByteCount + 32)
        #expect(outcome.client.sessionID == outcome.server.sessionID)
        #expect(outcome.client.sessionID.readableBytes == hashByteCount)

        let client = outcome.client.keys
        let server = outcome.server.keys
        #expect(client.outboundEncryptionKey == server.inboundEncryptionKey)
        #expect(client.inboundEncryptionKey == server.outboundEncryptionKey)
        #expect(client.initialOutboundIV == server.initialInboundIV)
        #expect(client.initialInboundIV == server.initialOutboundIV)
        #expect(client.outboundEncryptionKey.bitCount == 256)
        #expect(client.initialOutboundIV.count == 12)
        #expect(client.outboundEncryptionKey != client.inboundEncryptionKey)
        #expect(client.initialOutboundIV != client.initialInboundIV)

        // Another exchange has other keys.
        #expect(try exchange().client.keys != client)
    }

    /// A cipher may want more key than the hash is long.
    func keysLongerThanTheHashAreAgreedOnToo() throws {
        let outcome = try exchange(sizes: ExpectedKeySizes(ivSize: 70, encryptionKeySize: 150, macKeySize: 64))
        let client = outcome.client.keys
        let server = outcome.server.keys
        #expect(client.outboundEncryptionKey == server.inboundEncryptionKey)
        #expect(client.inboundMACKey == server.outboundMACKey)
        #expect(client.initialOutboundIV == server.initialInboundIV)
        #expect(client.outboundEncryptionKey.bitCount == 150 * 8)
        #expect(client.outboundMACKey.bitCount == 64 * 8)
        #expect(client.initialInboundIV.count == 70)
    }

    func aLaterExchangeKeepsTheSessionIdentifier() throws {
        let first = try exchange()
        let second = try exchange(previousSessionIdentifier: first.client.sessionID)
        #expect(second.client.sessionID == first.client.sessionID)
        #expect(second.server.sessionID == first.client.sessionID)
        #expect(second.client.keys.outboundEncryptionKey == second.server.keys.inboundEncryptionKey)
        #expect(second.client.keys != first.client.keys)
    }

    func whatIsNotTheRightLengthIsRefused() {
        for change: (inout ByteBuffer) -> Void in [
            { $0.moveWriterIndex(to: $0.writerIndex - 1) }, { $0.writeInteger(UInt8(0)) }, { $0.clear() }
        ] {
            #expect { try exchange(clientSends: change) } throws: { error in
                (error as? NIOSSHError)?.type == .protocolViolation
            }
            #expect { try exchange(serverSends: change) } throws: { error in
                (error as? NIOSSHError)?.type == .protocolViolation
            }
        }
    }

    /// The server signs the exchange hash, which has in it what each side
    /// sent and the secret: a client that was sent something else, or sent
    /// something else, does not have the hash the signature is for.
    func aChangedMessageDoesNotPassTheSignature() {
        let curveKey = Method.ciphertextByteCount + 7
        for change in [flipBit(at: 0), flipBit(at: Method.ciphertextByteCount - 1), flipBit(at: curveKey)] {
            #expect { try exchange(serverSends: change) } throws: { error in
                (error as? NIOSSHError)?.type == .invalidExchangeHashSignature
            }
        }
        #expect { try exchange(clientSends: flipBit(at: Method.publicKeyByteCount + 7)) } throws: { error in
            (error as? NIOSSHError)?.type == .invalidExchangeHashSignature
        }
    }

    /// An X25519 key of all zeros would make that half of the secret all
    /// zeros whatever the other side's key (RFC 8731 §3).
    func anX25519KeyThatGivesNoSecretIsRefused() {
        let zero: (inout ByteBuffer) -> Void = { $0.setRepeatingByte(0, count: 32, at: $0.writerIndex - 32) }
        #expect(throws: (any Error).self) { try exchange(clientSends: zero) }
        #expect(throws: (any Error).self) { try exchange(serverSends: zero) }
    }
}

private final class NoLogin: NIOSSHClientUserAuthenticationDelegate {
    func nextAuthenticationType(
        availableMethods: NIOSSHAvailableUserAuthenticationMethods,
        nextChallengePromise: EventLoopPromise<NIOSSHUserAuthenticationOffer?>
    ) {
        nextChallengePromise.succeed(nil)
    }
}

private final class AnyHost: NIOSSHClientServerAuthenticationDelegate {
    func validateHostKey(hostKey: NIOSSHPublicKey, validationCompletePromise: EventLoopPromise<Void>) {
        validationCompletePromise.succeed(())
    }
}
