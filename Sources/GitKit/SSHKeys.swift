internal import Crypto
import Foundation

/// The kinds of key Wye signs SSH logins with. The elliptic-curve ones are
/// CryptoKit's; RSA is the Security framework's, see ``RSAKey``.
public enum SSHKeyKind: String, Hashable, Sendable, Codable, CaseIterable {
    case ed25519
    case ecdsaP256
    case ecdsaP384
    case ecdsaP521
    /// Of any length from 2048 bits. A signature names its hash instead:
    /// `rsa-sha2-512`, or `rsa-sha2-256`.
    case rsa

    /// The lengths, in bits, a new RSA key can be made with.
    public static let rsaLengths = RSAKey.generatedBits

    /// The algorithm's name in SSH, as the first word of a public key line.
    public var algorithm: String {
        switch self {
        case .ed25519: "ssh-ed25519"
        case .ecdsaP256: "ecdsa-sha2-nistp256"
        case .ecdsaP384: "ecdsa-sha2-nistp384"
        case .ecdsaP521: "ecdsa-sha2-nistp521"
        case .rsa: "ssh-rsa"
        }
    }

    /// How the interface names it.
    public var displayName: String {
        switch self {
        case .ed25519: "Ed25519"
        case .ecdsaP256: "ECDSA P-256"
        case .ecdsaP384: "ECDSA P-384"
        case .ecdsaP521: "ECDSA P-521"
        case .rsa: "RSA"
        }
    }

    init?(algorithm: String) {
        guard let kind = Self.allCases.first(where: { $0.algorithm == algorithm }) else { return nil }
        self = kind
    }

    /// The curve's name inside an ECDSA key blob.
    var curveName: String? {
        switch self {
        case .ed25519, .rsa: nil
        case .ecdsaP256: "nistp256"
        case .ecdsaP384: "nistp384"
        case .ecdsaP521: "nistp521"
        }
    }

    /// The length of the private scalar, which an `mpint` may write shorter.
    /// An RSA key has none of one length.
    var privateKeyLength: Int {
        switch self {
        case .ed25519, .ecdsaP256: 32
        case .ecdsaP384: 48
        case .ecdsaP521: 66
        case .rsa: 0
        }
    }
}

/// Why a key could not be read or used.
public enum SSHKeyError: Error, Hashable, Sendable, LocalizedError {
    /// Not an OpenSSH private key, or a damaged one.
    case invalidFormat
    /// An RSA key too short to be safe; how many bits it has.
    case rsaKeyTooShort(bits: Int)
    /// Another kind of key, such as DSA or a security key; the algorithm's name.
    case unsupportedKind(String)
    /// The key is protected by a passphrase and none was given.
    case passphraseRequired
    case wrongPassphrase
    /// Encrypted with a cipher or key derivation Wye does not implement.
    case unsupportedEncryption(String)
    /// The file holds more than one key.
    case multipleKeys

    public var errorDescription: String? {
        switch self {
        case .invalidFormat:
            "This is not an OpenSSH private key. It should begin with “-----BEGIN OPENSSH PRIVATE KEY-----”."
        case .rsaKeyTooShort(let bits):
            "This RSA key has \(bits) bits, which is too short to be safe. Use an RSA key of \(RSAKey.minimumBits) bits or more, or an Ed25519 or ECDSA key."
        case .unsupportedKind(let name):
            "Wye can’t use \(name) keys. Use an Ed25519, ECDSA or RSA key."
        case .passphraseRequired:
            "This key is protected by a passphrase."
        case .wrongPassphrase:
            "The passphrase is not right for this key."
        case .unsupportedEncryption(let name):
            "This key is encrypted with \(name), which Wye can’t read. Remove its passphrase with ssh-keygen -p first, then import it."
        case .multipleKeys:
            "The file holds more than one key. Import one key at a time."
        }
    }
}

extension SSHKeyError {
    var isRSAKeyTooShort: Bool {
        if case .rsaKeyTooShort = self { return true }
        return false
    }
}

/// A public key as SSH writes it: the algorithm and the key's wire-format blob.
public struct SSHPublicKey: Hashable, Sendable {
    /// Such as `ssh-ed25519`.
    public let algorithm: String
    /// The key in SSH's wire format, which the fingerprint is taken over.
    public let blob: Data

    init(algorithm: String, blob: Data) {
        self.algorithm = algorithm
        self.blob = blob
    }

    /// Reads a line such as `ssh-ed25519 AAAA… comment`, the comment ignored.
    public init(openSSH line: String) throws {
        let fields = line.split(whereSeparator: \.isWhitespace)
        guard fields.count >= 2, let blob = Data(base64Encoded: String(fields[1])) else {
            throw SSHKeyError.invalidFormat
        }
        var reader = SSHWireReader(blob)
        guard try reader.readText() == String(fields[0]) else { throw SSHKeyError.invalidFormat }
        self.init(algorithm: String(fields[0]), blob: blob)
    }

    public var kind: SSHKeyKind? { SSHKeyKind(algorithm: algorithm) }

    /// `ssh-ed25519 AAAA…`, what a hosting service wants pasted in.
    public var openSSH: String {
        "\(algorithm) \(blob.base64EncodedString())"
    }

    /// `SHA256:…`, as ssh and ssh-keygen show it.
    public var fingerprint: String {
        let digest = Data(SHA256.hash(data: blob)).base64EncodedString()
        return "SHA256:" + digest.replacingOccurrences(of: "=", with: "")
    }

    /// The interface's name for the kind of key, such as `Ed25519`, or
    /// `RSA 4096` with an RSA key's length.
    public var displayName: String {
        guard let kind else { return algorithm }
        if let bitCount { return "\(kind.displayName) \(bitCount)" }
        return kind.displayName
    }

    /// An RSA key's length in bits; `nil` for the other kinds, whose
    /// length their name gives.
    public var bitCount: Int? {
        kind == .rsa ? RSAKey.PublicNumbers(sshBlob: blob)?.bitCount : nil
    }
}

/// A private key to log in to SSH hosts with.
///
/// The key material is kept as CryptoKit's raw representation, so that the
/// value can be stored and passed around without any of the SSH library's
/// types. Its description never shows the key.
public struct SSHPrivateKey: Hashable, Sendable, Codable, CustomStringConvertible, CustomDebugStringConvertible {
    public let kind: SSHKeyKind
    /// Ed25519's 32-byte seed, the ECDSA private scalar, or an RSA key as
    /// PKCS #1's `RSAPrivateKey` in DER.
    public let rawRepresentation: Data
    public var comment: String

    /// Checks that the material is a valid key of that kind.
    public init(kind: SSHKeyKind, rawRepresentation: Data, comment: String = "") throws {
        self.kind = kind
        self.rawRepresentation = rawRepresentation
        self.comment = comment
        _ = try publicKeyBlob()
        if kind == .rsa { try RSAKey.validate(pkcs1: rawRepresentation) }
    }

    /// A new Ed25519 key.
    public static func generateEd25519(comment: String) -> SSHPrivateKey {
        generate(.ed25519, comment: comment)
    }

    /// A new key of any kind, from the system's random number generator.
    /// `rsaLength` is an RSA key's length in bits, one of
    /// ``SSHKeyKind/rsaLengths``; making one takes a moment.
    public static func generate(_ kind: SSHKeyKind, rsaLength: Int = 4096, comment: String) -> SSHPrivateKey {
        let raw = switch kind {
        case .ed25519: Curve25519.Signing.PrivateKey().rawRepresentation
        case .ecdsaP256: P256.Signing.PrivateKey().rawRepresentation
        case .ecdsaP384: P384.Signing.PrivateKey().rawRepresentation
        case .ecdsaP521: P521.Signing.PrivateKey().rawRepresentation
        // The system makes a key of any length asked for here.
        case .rsa: try! RSAKey.generate(bits: max(rsaLength, RSAKey.minimumBits))
        }
        // A fresh key's raw representation is always valid.
        return try! SSHPrivateKey(kind: kind, rawRepresentation: raw, comment: comment)
    }

    /// Reads an OpenSSH private key file (`-----BEGIN OPENSSH PRIVATE KEY-----`),
    /// decrypting it with `passphrase` if it has one.
    public init(openSSHPrivateKey text: String, passphrase: String? = nil) throws {
        self = try OpenSSHPrivateKeyFile.read(text, passphrase: passphrase)
    }

    /// Whether an OpenSSH private key file is protected by a passphrase.
    public static func isEncrypted(openSSHPrivateKey text: String) throws -> Bool {
        try OpenSSHPrivateKeyFile.isEncrypted(text)
    }

    public var publicKey: SSHPublicKey {
        // `init` has checked the material.
        SSHPublicKey(algorithm: kind.algorithm, blob: try! publicKeyBlob())
    }

    /// The public key line with the comment, as `ssh-keygen -y` writes it.
    public var openSSHPublicKey: String {
        comment.isEmpty ? publicKey.openSSH : publicKey.openSSH + " " + comment
    }

    public var description: String {
        "SSHPrivateKey(\(kind.displayName), \(publicKey.fingerprint))"
    }

    public var debugDescription: String { description }

    private func publicKeyBlob() throws -> Data {
        var writer = SSHWireWriter()
        writer.write(string: kind.algorithm)
        switch kind {
        case .ed25519:
            let key = try Curve25519.Signing.PrivateKey(rawRepresentation: rawRepresentation)
            writer.write(string: key.publicKey.rawRepresentation)
        case .ecdsaP256:
            writer.write(string: kind.curveName!)
            writer.write(string: try P256.Signing.PrivateKey(rawRepresentation: rawRepresentation).publicKey.x963Representation)
        case .ecdsaP384:
            writer.write(string: kind.curveName!)
            writer.write(string: try P384.Signing.PrivateKey(rawRepresentation: rawRepresentation).publicKey.x963Representation)
        case .ecdsaP521:
            writer.write(string: kind.curveName!)
            writer.write(string: try P521.Signing.PrivateKey(rawRepresentation: rawRepresentation).publicKey.x963Representation)
        case .rsa:
            let numbers = try RSAKey.publicNumbers(pkcs1: rawRepresentation)
            writer.write(mpint: numbers.exponent)
            writer.write(mpint: numbers.modulus)
        }
        return writer.data
    }
}
