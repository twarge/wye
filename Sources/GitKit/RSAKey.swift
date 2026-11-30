import Foundation
import Security

/// RSA keys as SSH uses them, on the Security framework.
///
/// Every operation with a key is the system's: making one, signing and
/// verifying all go through `SecKey`. What is here is the file formats
/// around that: a private key is kept as PKCS #1's `RSAPrivateKey` in DER,
/// which is what the framework takes and gives, and OpenSSH's own key file
/// has to be rewritten as one.
enum RSAKey {
    /// Shorter keys are refused, as NIST SP 800-131A has it.
    static let minimumBits = 2048
    /// The sizes New SSH Key offers.
    static let generatedBits = [3072, 4096]

    /// The hash of an RSA signature, which gives the SSH algorithm its name.
    /// The SHA-1 scheme, named `ssh-rsa` like the key format, is not spoken.
    enum Hash: String, CaseIterable {
        case sha256 = "rsa-sha2-256"
        case sha512 = "rsa-sha2-512"

        var algorithm: SecKeyAlgorithm {
            switch self {
            case .sha256: .rsaSignatureMessagePKCS1v15SHA256
            case .sha512: .rsaSignatureMessagePKCS1v15SHA512
            }
        }
    }

    /// A public key's two numbers, unsigned and big-endian.
    struct PublicNumbers: Hashable {
        var modulus: Data
        var exponent: Data

        var bitCount: Int {
            let modulus = modulus.drop { $0 == 0 }
            guard let first = modulus.first else { return 0 }
            return modulus.count * 8 - first.leadingZeroBitCount
        }

        /// PKCS #1's `RSAPublicKey`.
        var pkcs1: Data {
            DER.sequence(DER.integer(modulus) + DER.integer(exponent))
        }

        /// From an `ssh-rsa` key blob: the name, `mpint e`, `mpint n`.
        init?(sshBlob blob: Data) {
            var reader = SSHWireReader(blob)
            guard (try? reader.readText()) == "ssh-rsa",
                  let exponent = try? reader.readUnsignedMPInt(),
                  let modulus = try? reader.readUnsignedMPInt(), reader.isAtEnd else { return nil }
            self.init(modulus: modulus, exponent: exponent)
        }

        init(modulus: Data, exponent: Data) {
            self.modulus = modulus
            self.exponent = exponent
        }
    }

    // MARK: Keys

    /// A new key's `RSAPrivateKey`.
    static func generate(bits: Int) throws -> Data {
        let attributes: [CFString: Any] = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeySizeInBits: bits]
        var error: Unmanaged<CFError>?
        guard let key = SecKeyCreateRandomKey(attributes as CFDictionary, &error),
              let data = SecKeyCopyExternalRepresentation(key, &error) else {
            throw error?.takeRetainedValue() as (any Error)? ?? SSHKeyError.invalidFormat
        }
        return data as Data
    }

    /// The system's key for an `RSAPrivateKey`. It is not put in a keychain.
    static func privateKey(pkcs1: Data) throws -> SecKey {
        let attributes: [CFString: Any] = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPrivate]
        guard let key = SecKeyCreateWithData(pkcs1 as CFData, attributes as CFDictionary, nil) else {
            throw SSHKeyError.invalidFormat
        }
        return key
    }

    /// The public numbers in an `RSAPrivateKey`: `SEQUENCE { version, n, e, … }`.
    static func publicNumbers(pkcs1: Data) throws -> PublicNumbers {
        var reader = DER.Reader(pkcs1)
        var body = DER.Reader(try reader.read(DER.sequenceTag))
        _ = try body.read(DER.integerTag)
        let modulus = try body.readUnsignedInteger()
        let exponent = try body.readUnsignedInteger()
        return PublicNumbers(modulus: modulus, exponent: exponent)
    }

    /// Checks that an `RSAPrivateKey` is one the system takes, is long
    /// enough, and that its parts belong together: a signature made with it
    /// has to verify with its own public numbers.
    static func validate(pkcs1: Data) throws {
        let numbers = try publicNumbers(pkcs1: pkcs1)
        guard numbers.bitCount >= minimumBits else { throw SSHKeyError.rsaKeyTooShort(bits: numbers.bitCount) }
        let probe = Data("wye".utf8)
        let signature = try sign(probe, pkcs1: pkcs1, hash: .sha256)
        guard isValid(signature, for: probe, key: numbers, hash: .sha256) else { throw SSHKeyError.invalidFormat }
    }

    static func sign(_ message: Data, pkcs1: Data, hash: Hash) throws -> Data {
        var error: Unmanaged<CFError>?
        guard let signature = SecKeyCreateSignature(try privateKey(pkcs1: pkcs1), hash.algorithm, message as CFData, &error) else {
            throw error?.takeRetainedValue() as (any Error)? ?? SSHKeyError.invalidFormat
        }
        return signature as Data
    }

    static func isValid(_ signature: Data, for message: Data, key: PublicNumbers, hash: Hash) -> Bool {
        guard key.bitCount >= minimumBits else { return false }
        let attributes: [CFString: Any] = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPublic]
        guard let publicKey = SecKeyCreateWithData(key.pkcs1 as CFData, attributes as CFDictionary, nil) else {
            return false
        }
        // As long as the modulus, though some signers drop leading zeros.
        let length = key.modulus.drop { $0 == 0 }.count
        guard signature.count <= length else { return false }
        let padded = Data(repeating: 0, count: length - signature.count) + signature
        return SecKeyVerifySignature(publicKey, hash.algorithm, message as CFData, padded as CFData, nil)
    }

    // MARK: Formats

    /// An `RSAPrivateKey` from the numbers OpenSSH's key file holds. PKCS #1
    /// also wants the two exponents reduced by each prime, which OpenSSH
    /// leaves out.
    static func pkcs1(
        modulus: Data, publicExponent: Data, privateExponent: Data, prime1: Data, prime2: Data, coefficient: Data
    ) throws -> Data {
        guard let exponent1 = BigNumber.remainder(privateExponent, dividedBy: BigNumber.minusOne(prime1)),
              let exponent2 = BigNumber.remainder(privateExponent, dividedBy: BigNumber.minusOne(prime2)) else {
            throw SSHKeyError.invalidFormat
        }
        let numbers = [modulus, publicExponent, privateExponent, prime1, prime2, exponent1, exponent2, coefficient]
        return DER.sequence(DER.integer(Data([0])) + numbers.reduce(Data()) { $0 + DER.integer($1) })
    }

    /// The `RSAPrivateKey` inside a PKCS #8 `PrivateKeyInfo`, or `nil` when
    /// the key in it is of another kind.
    static func pkcs1(fromPKCS8 der: Data) throws -> Data? {
        // rsaEncryption, 1.2.840.113549.1.1.1.
        let rsaEncryption = Data([0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x01, 0x01])
        var reader = DER.Reader(der)
        var body = DER.Reader(try reader.read(DER.sequenceTag))
        _ = try body.read(DER.integerTag)
        var algorithm = DER.Reader(try body.read(DER.sequenceTag))
        guard try algorithm.read(DER.objectIdentifierTag) == rsaEncryption else { return nil }
        return try body.read(DER.octetStringTag)
    }
}

/// The little of DER that RSA's key formats take.
enum DER {
    static let integerTag: UInt8 = 0x02
    static let octetStringTag: UInt8 = 0x04
    static let objectIdentifierTag: UInt8 = 0x06
    static let sequenceTag: UInt8 = 0x30

    static func element(_ tag: UInt8, _ content: Data) -> Data {
        var data = Data([tag])
        if content.count < 0x80 {
            data.append(UInt8(content.count))
        } else {
            let length = withUnsafeBytes(of: UInt32(content.count).bigEndian) { Data($0) }.drop { $0 == 0 }
            data.append(0x80 | UInt8(length.count))
            data.append(contentsOf: length)
        }
        return data + content
    }

    static func sequence(_ content: Data) -> Data {
        element(sequenceTag, content)
    }

    /// A positive number: no leading zeros, but one in front when the top
    /// bit is set, or it would read as negative.
    static func integer(_ magnitude: Data) -> Data {
        let trimmed = Data(magnitude.drop { $0 == 0 })
        guard let first = trimmed.first else { return element(integerTag, Data([0])) }
        return element(integerTag, first & 0x80 != 0 ? Data([0]) + trimmed : trimmed)
    }

    struct Reader {
        private var bytes: ArraySlice<UInt8>

        init(_ data: Data) {
            bytes = [UInt8](data)[...]
        }

        /// The content of the next element, which has to have this tag.
        mutating func read(_ tag: UInt8) throws -> Data {
            guard bytes.count >= 2, bytes.removeFirst() == tag else { throw SSHKeyError.invalidFormat }
            var length = Int(bytes.removeFirst())
            if length & 0x80 != 0 {
                let count = length & 0x7F
                guard count >= 1, count <= 3, bytes.count >= count else { throw SSHKeyError.invalidFormat }
                length = bytes.prefix(count).reduce(0) { $0 << 8 | Int($1) }
                bytes.removeFirst(count)
            }
            guard bytes.count >= length else { throw SSHKeyError.invalidFormat }
            defer { bytes.removeFirst(length) }
            return Data(bytes.prefix(length))
        }

        /// A positive INTEGER's magnitude, without the sign byte.
        mutating func readUnsignedInteger() throws -> Data {
            let content = try read(DER.integerTag)
            guard let first = content.first, first & 0x80 == 0 else { throw SSHKeyError.invalidFormat }
            return Data(content.drop { $0 == 0 })
        }
    }
}

/// Unsigned big-endian numbers, for the one sum a key file's import needs.
/// Not constant-time: it runs once, on this device, on a key being read
/// from a file that is already here.
enum BigNumber {
    /// `value - 1`; `value` is not zero.
    static func minusOne(_ value: Data) -> Data {
        var bytes = [UInt8](value)
        for index in bytes.indices.reversed() {
            if bytes[index] == 0 {
                bytes[index] = 0xFF
            } else {
                bytes[index] -= 1
                break
            }
        }
        return Data(bytes)
    }

    /// `value mod modulus`, by long division a bit at a time. `nil` when
    /// the modulus is zero.
    static func remainder(_ value: Data, dividedBy modulus: Data) -> Data? {
        let divisor = [UInt8](modulus.drop { $0 == 0 })
        guard !divisor.isEmpty else { return nil }
        // One byte wider than the divisor, so that shifting cannot overflow.
        var remainder = [UInt8](repeating: 0, count: divisor.count + 1)
        let padded = [0] + divisor
        for byte in value {
            for bit in (0..<8).reversed() {
                var carry = (byte >> UInt8(bit)) & 1
                for index in remainder.indices.reversed() {
                    let next = remainder[index] >> 7
                    remainder[index] = remainder[index] << 1 | carry
                    carry = next
                }
                if !remainder.lexicographicallyPrecedes(padded) {
                    var borrow = 0
                    for index in remainder.indices.reversed() {
                        let difference = Int(remainder[index]) - Int(padded[index]) - borrow
                        remainder[index] = UInt8(truncatingIfNeeded: difference)
                        borrow = difference < 0 ? 1 : 0
                    }
                }
            }
        }
        return Data(remainder.drop { $0 == 0 })
    }
}
