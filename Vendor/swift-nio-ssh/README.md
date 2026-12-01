# SwiftNIO SSH, with RSA and keyboard-interactive login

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

Nothing else differs from the release. The package's tests, benchmarks and
example programs are not carried; Wye's own tests run this code against
OpenSSH's `sshd` and `ssh-keygen` (`Tests/GitKitTests`).

## Updating

Copy `Sources/NIOSSH` from the new release over this one and make the
changes above again; a search for `Changed for Wye`, for `rsa` and for
`keyboardInteractive` and `UserAuthInfo` in this folder finds them all.
