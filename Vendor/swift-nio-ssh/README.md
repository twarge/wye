# SwiftNIO SSH, with RSA, keyboard-interactive login and post-quantum key exchange

This is the library target of [SwiftNIO SSH](https://github.com/apple/swift-nio-ssh),
version 0.15.1 (revision `d1985926494b624e751b379009dc83f3395fd88a`), copied
here and changed. It is licensed under the Apache License 2.0, in
`LICENSE.txt`; the changes are under the same licence.

## Why it is a copy

SwiftNIO SSH has Ed25519 and ECDSA keys and no RSA, and no way for the
program using it to add a kind of key. Wye needs RSA keys, for the hosts and
the policies that ask for them, so the keys are added to the library itself.

It also logs in with a key or a password and in no other way. Some servers
want a second step after the key, by the keyboard-interactive method
(RFC 4256), and a client that cannot take it is not let in, whatever its
key. The method cannot be added from outside either: its messages are the
library's own.

And its key exchanges are all over elliptic curves, which a quantum computer
would break: a connection recorded today could be read once there is one.
OpenSSH asks first for a hybrid exchange, a post-quantum mechanism and
X25519 together, and so does Wye. The list of exchanges is the library's own
as well.

## What was changed

- `Sources/NIOSSH/Keys And Signatures/NIOSSHRSA.swift` is new: RSA public
  and private keys and signatures (RFC 4253 §6.6, RFC 8332). The arithmetic
  is the Security framework's (`SecKey`), so this copy builds only for
  Apple's platforms. `NIOSSHPrivateKey.init(rsaKey:)` is the one addition
  to the public interface.
- Only the SHA-2 schemes are spoken, `rsa-sha2-512` and `rsa-sha2-256`. A
  signature in the SHA-1 scheme, `ssh-rsa`, is refused, and so is a key of
  fewer than 2048 bits.
- These files have an RSA case added where they switch over the kinds of key
  or signature, and say so in a line under their header:
  `NIOSSHPublicKey.swift`, `NIOSSHPrivateKey.swift`, `NIOSSHSignature.swift`,
  `NIOSSHCertifiedPublicKey.swift`.
- `SSHKeyExchangeStateMachine.swift` offers the two RSA schemes as host key
  algorithms, after the others, and checks an RSA host key's signature is in
  the scheme agreed on.
- `SSHMessages.swift`, `UserAuthSignablePayload.swift` and
  `UserAuthenticationStateMachine.swift` name an RSA key by its signature
  scheme in user authentication, as RFC 8332 §3.1 has it, where the other
  kinds are named by the key's own prefix.

Keyboard-interactive login, for a client only:

- `UserAuthenticationMethod.swift` has the method among those a server can
  say it takes (`.keyboardInteractive`, which `.all` leaves out, a server
  here being unable to do it), the offer of it, and
  `NIOSSHKeyboardInteractiveChallenge`: a round of the server's questions.
- `ClientUserAuthenticationDelegate.swift` has two more methods, each with
  an implementation of its own so that a delegate written before still
  builds. One is `nextAuthenticationType` told as well whether the last
  offer was a partial success: without that a delegate cannot tell a server
  that took its key and wants more from one that takes no keys. The other
  answers a challenge.
- `SSHMessages.swift` has the method in a request, and the two messages of
  RFC 4256, the information request and its response. The request has the
  number of the public key acknowledgement, 60, so `SSHPacketParser.swift`
  is told which to read, by `SSHConnectionStateMachine.swift`, from the
  method in progress.
- `UserAuthenticationStateMachine.swift` follows the exchange inside the
  one request it belongs to, and `AcceptsUserAuthMessages.swift` and
  `SendsUserAuthMessages.swift` pass its messages on. A server that is
  asked for the method turns it down.

Hybrid post-quantum key exchange, `mlkem768x25519-sha256` (RFC 10042):

- `Key Exchange/HybridKeyExchange.swift` is new: the exchange, which is the
  elliptic curve one's two messages with more in them, and its method,
  ML-KEM-768 with X25519. ML-KEM-768 is CryptoKit's. The exchange is behind
  the protocol the elliptic curve exchange is behind, in
  `EllipticCurveKeyExchange.swift`, where making an exchange can now throw.
- `SSHKeyExchangeStateMachine.swift` lists it ahead of the elliptic curves.
- `Package.swift` has the platforms at the releases CryptoKit has ML-KEM
  from, macOS, iOS and visionOS 26, which are Wye's own.

Nothing else differs from the release. The package's tests, benchmarks and
example programs are not carried; Wye's own tests run this code against
OpenSSH's `sshd` and `ssh-keygen` (`Tests/GitKitTests`), and the server's
side of the hybrid exchange against the client's
(`SSHKeyExchangeTests.swift`).

## What is kept and not built

`Disabled/SNTRUP761.swift` is the other hybrid exchange OpenSSH has,
`sntrup761x25519-sha512` (RFC 9941, and under OpenSSH's earlier name for it,
`sntrup761x25519-sha512@openssh.com`): Streamlined NTRU Prime sntrup761 with
X25519. No library of the operating system has sntrup761, so the file has
the whole of it, written out after the reference implementation its
designers put in the public domain. Wye is to keep to the cryptography
Apple provides, so the file is outside the package's sources: it is in no
build and no server is asked for it. When it was set aside, in December
2026, it agreed with OpenSSH 10.5's `sshd` and with GitHub's server.

To turn it on, move it to `Sources/NIOSSH/Key Exchange`, move
`Disabled/SNTRUP761Tests.swift` to Wye's `Tests/GitKitTests`, and add
`HybridKeyExchange<SNTRUP761X25519SHA512>.self` to the list in
`SSHKeyExchangeStateMachine.swift`, after ML-KEM's. The tests against
`sshd` then take its two names in with the rest.

## Updating

Copy `Sources/NIOSSH` from the new release over this one and make the
changes above again; a search for `Changed for Wye`, for `rsa` and for
`keyboardInteractive` and `UserAuthInfo` in this folder finds them all. The
files that are new say `Added for Wye`, and are kept as they are.
