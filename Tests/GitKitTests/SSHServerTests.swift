import Foundation
import GitKit
@testable import NIOSSH
import Testing

/// An OpenSSH server run by the test, as the current user, on a free port
/// of 127.0.0.1, with a host key and an authorized client key of its own.
/// It never sees the user's keys, agent or `~/.ssh`.
final class LocalSSHServer: @unchecked Sendable {
    static let sshd = "/usr/sbin/sshd"
    static var isAvailable: Bool { FileManager.default.isExecutableFile(atPath: sshd) }

    let folder: TemporaryFolder
    private(set) var port: Int
    let user: String
    /// The key the server presents, and the one it lets in.
    let hostKey: SSHPublicKey
    let clientKey: SSHPrivateKey
    /// Lines of sshd_config put before the server's own, which they override.
    let options: [String]
    private var process = pid_t()

    /// `hostKey` and `clientKey` are ssh-keygen's options for each key.
    init(
        hostKey hostOptions: [String] = ["-t", "ed25519"], clientKey clientOptions: [String] = ["-t", "ed25519"],
        options: [String] = []
    ) throws {
        self.options = options
        folder = try TemporaryFolder()
        let url = folder.url
        try folder.keygen("host_key", hostOptions, comment: "host")
        let client = try folder.keygen("client_key", clientOptions, comment: "client")
        clientKey = try SSHPrivateKey(openSSHPrivateKey: client)
        hostKey = try SSHPublicKey(openSSH: try folder.read("host_key.pub"))
        try FileManager.default.copyItem(at: url.appending(path: "client_key.pub"), to: url.appending(path: "authorized_keys"))
        user = NSUserName()
        port = 0
        // A free port can be taken by another test's connection before sshd
        // binds it; then try another.
        for attempt in 1...5 {
            port = try Self.freePort()
            do {
                try start()
                return
            } catch is FixtureError where attempt < 5 && log.contains("Address already in use") {
                continue
            }
        }
        throw FixtureError(message: "sshd found no free port.")
    }

    private func start() throws {
        let url = folder.url
        try """
        \(options.joined(separator: "\n"))
        Port \(port)
        ListenAddress 127.0.0.1
        HostKey \(url.path)/host_key
        AuthorizedKeysFile \(url.path)/authorized_keys
        PasswordAuthentication no
        KbdInteractiveAuthentication no
        PubkeyAuthentication yes
        UsePAM no
        StrictModes no
        PidFile \(url.path)/sshd.pid
        SetEnv GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
        """.write(to: url.appending(path: "sshd_config"), atomically: true, encoding: .utf8)

        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_addopen(
            &actions, STDERR_FILENO, url.appending(path: "sshd.log").path, O_WRONLY | O_CREAT | O_TRUNC, 0o600
        )
        posix_spawn_file_actions_adddup2(&actions, STDERR_FILENO, STDOUT_FILENO)
        var arguments = ([Self.sshd, "-D", "-e", "-f", url.appending(path: "sshd_config").path] as [String])
            .map { strdup($0) } + [nil]
        var environment = (["PATH=/usr/bin:/bin:/usr/sbin:/sbin", "HOME=\(url.path)"] as [String])
            .map { strdup($0) } + [nil]
        defer { (arguments + environment).forEach { free($0) } }
        guard posix_spawn(&process, Self.sshd, &actions, nil, &arguments, &environment) == 0 else {
            throw FixtureError(message: "Could not launch sshd.")
        }
        try waitUntilListening()
    }

    deinit {
        stop()
    }

    func stop() {
        guard process != 0 else { return }
        kill(process, SIGTERM)
        var status: Int32 = 0
        while waitpid(process, &status, 0) == -1, errno == EINTR {}
        process = 0
        folder.remove()
    }

    var log: String { (try? folder.read("sshd.log")) ?? "" }

    /// The server's key as Wye would be shown it.
    var presentedHostKey: SSHHostKey {
        SSHHostKey(host: "127.0.0.1", port: port, publicKey: hostKey)
    }

    func url(_ path: URL) -> String {
        "ssh://\(user)@127.0.0.1:\(port)\(path.path)"
    }

    /// Options for a login in steps, `methods` being sshd's
    /// AuthenticationMethods, whose keyboard-interactive step is PAM's under
    /// the rules of `service`: one of macOS's own, since /etc/pam.d is not
    /// the test's to write. No test pairs a service that lets everyone
    /// through with methods that leave the key out.
    static func steps(_ methods: String, pam service: String) -> [String] {
        [
            "AuthenticationMethods \(methods)",
            "KbdInteractiveAuthentication yes",
            "UsePAM yes",
            "PAMServiceName \(service)"
        ]
    }

    /// The key exchanges Wye asks for, in the order it asks, that this
    /// machine's OpenSSH has too.
    static let keyExchanges: [String] = {
        let known = (try? runTool("/usr/bin/ssh", ["-Q", "kex"], in: FileManager.default.temporaryDirectory)) ?? ""
        let names = Set(known.split(whereSeparator: \.isNewline).map(String.init))
        return SSHKeyExchangeStateMachine.supportedKeyExchangeAlgorithms.map(String.init).filter(names.contains)
    }()

    /// The key exchange the server's log says each connection settled on,
    /// when its LogLevel is DEBUG1.
    var keyExchangesUsed: [String] {
        log.split(whereSeparator: \.isNewline).compactMap { line in
            line.range(of: "kex: algorithm: ").map { String(line[$0.upperBound...].prefix { $0 != " " }) }
        }
    }

    /// The modules a PAM service of this machine authenticates with, in
    /// order; empty if it has no such service.
    static func pamModules(_ service: String) -> [String] {
        let rules = (try? String(contentsOfFile: "/etc/pam.d/\(service)", encoding: .utf8)) ?? ""
        return rules.split(whereSeparator: \.isNewline).compactMap { line in
            let words = line.split(whereSeparator: \.isWhitespace)
            guard words.count >= 3, words[0] == "auth" else { return nil }
            return String(words[2])
        }
    }

    private static func freePort() throws -> Int {
        let socket = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        defer { close(socket) }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        address.sin_port = 0
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let bound = withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { address in
                bind(socket, address, length) == 0 && getsockname(socket, address, &length) == 0
            }
        }
        guard bound else { throw FixtureError(message: "No free port.") }
        return Int(UInt16(bigEndian: address.sin_port))
    }

    private func waitUntilListening() throws {
        for _ in 0..<100 {
            var status: Int32 = 0
            if waitpid(process, &status, WNOHANG) == process {
                process = 0
                throw FixtureError(message: "sshd stopped: \(log)")
            }
            let socket = Darwin.socket(AF_INET, SOCK_STREAM, 0)
            var address = sockaddr_in()
            address.sin_family = sa_family_t(AF_INET)
            address.sin_addr.s_addr = inet_addr("127.0.0.1")
            address.sin_port = UInt16(port).bigEndian
            let connected = withUnsafePointer(to: &address) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    connect(socket, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0
                }
            }
            close(socket)
            if connected { return }
            usleep(50_000)
        }
        throw FixtureError(message: "sshd did not start listening: \(log)")
    }
}

/// GitKit over SSH to a real OpenSSH server on this machine, checked with
/// the command line git on the server's side.
@Suite(.enabled(if: LocalSSHServer.isAvailable, "This machine has no /usr/sbin/sshd to test against."))
struct SSHServerTests {
    let server: LocalSSHServer
    let work: TemporaryFolder
    /// The bare repository the server serves, and a clone on disk of it
    /// standing for someone else.
    let remote: URL
    let knownHosts: KnownHosts

    init() throws {
        server = try LocalSSHServer()
        work = try TemporaryFolder()
        remote = work.url.appending(path: "remote.git")
        knownHosts = KnownHosts(file: work.url.appending(path: "known_hosts"), includeBuiltIn: false)
        let seed = work.url.appending(path: "seed")
        try FileManager.default.createDirectory(at: seed, withIntermediateDirectories: true)
        try git(["init", "--quiet", "--initial-branch=main"], in: seed)
        try "one\n".write(to: seed.appending(path: "a.txt"), atomically: true, encoding: .utf8)
        try git(["add", "a.txt"], in: seed)
        try git(["-c", "user.name=Seed", "-c", "user.email=seed@example.com", "commit", "--quiet", "-m", "First"], in: seed)
        try git(["clone", "--quiet", "--bare", seed.path, remote.path], in: work.url)
    }

    private func finish() {
        server.stop()
        work.remove()
    }

    @discardableResult
    private func git(_ arguments: [String], in directory: URL) throws -> String {
        try runTool("/usr/bin/git", arguments, in: directory, home: work.url)
    }

    private func credentials(_ keys: [SSHPrivateKey]? = nil) -> TestCredentials {
        TestCredentials(keys: keys ?? [server.clientKey], knownHosts: knownHosts)
    }

    private func trustServer() throws {
        try knownHosts.trust(server.presentedHostKey)
    }

    private func clone(into name: String, credentials: TestCredentials? = nil, url: String? = nil) async throws -> Repository {
        try await Repository.clone(
            from: url ?? server.url(remote), to: work.url.appending(path: name),
            credentials: credentials ?? self.credentials()
        )
    }

    // MARK: Host keys

    @Test func anUnknownHostKeyIsRefusedThenWorksOnceTrusted() async throws {
        defer { finish() }
        await #expect(throws: RemoteError.unknownHostKey(server.presentedHostKey)) {
            _ = try await clone(into: "refused")
        }
        #expect(!FileManager.default.fileExists(atPath: work.url.appending(path: "refused").path))
        // The fingerprint shown is the one ssh-keygen gives for the server's key.
        #expect(server.presentedHostKey.fingerprint == (try server.folder.fingerprint("host_key.pub")))

        try trustServer()
        _ = try await clone(into: "trusted")
        #expect(try git(["rev-parse", "HEAD"], in: work.url.appending(path: "trusted"))
                == (try git(["rev-parse", "main"], in: remote)))
    }

    @Test func aChangedHostKeyIsAMismatch() async throws {
        defer { finish() }
        let other = SSHPrivateKey.generateEd25519(comment: "").publicKey
        try knownHosts.trust(SSHHostKey(host: "127.0.0.1", port: server.port, publicKey: other))
        await #expect(throws: RemoteError.hostKeyChanged(server.presentedHostKey, known: other)) {
            _ = try await clone(into: "mismatch")
        }
    }

    // MARK: Logging in

    @Test func aKeyTheServerDoesNotKnowIsRejected() async throws {
        defer { finish() }
        try trustServer()
        let user = server.user
        await #expect(throws: RemoteError.sshKeysRejected(host: "127.0.0.1", username: user)) {
            _ = try await clone(into: "wrong", credentials: credentials([.generateEd25519(comment: "stranger")]))
        }
        await #expect(throws: RemoteError.sshKeyRequired(host: "127.0.0.1", username: user)) {
            _ = try await clone(into: "none", credentials: credentials([]))
        }
        // A key the server does not know, then one it does: the second gets in.
        _ = try await clone(into: "second", credentials: credentials([.generateEd25519(comment: ""), server.clientKey]))
    }

    // MARK: A second step after the key

    /// A server that checks the account after the key, as one with PAM
    /// behind it does: it takes the key as one step of two, then asks
    /// nothing in a keyboard-interactive round and waits for the empty
    /// answer. The key here is ECDSA, as the one this was found with.
    @Test(.enabled(
        if: LocalSSHServer.pamModules("passwd") == ["pam_permit.so"],
        "This machine has no PAM service that lets everyone through without asking."
    ))
    func aSecondStepThatAsksNothingIsAcknowledged() async throws {
        defer { finish() }
        let steps = try LocalSSHServer(
            clientKey: ["-t", "ecdsa"], options: LocalSSHServer.steps("publickey,keyboard-interactive", pam: "passwd")
        )
        defer { steps.stop() }
        try knownHosts.trust(steps.presentedHostKey)
        let local = work.url.appending(path: "steps")

        // The second step lets nobody in by itself: the key comes first.
        let user = steps.user
        await #expect(throws: RemoteError.sshKeysRejected(host: "127.0.0.1", username: user)) {
            let stranger = TestCredentials(keys: [.generateEd25519(comment: "stranger")], knownHosts: knownHosts)
            _ = try await Repository.clone(from: steps.url(remote), to: local, credentials: stranger)
        }
        #expect(!steps.log.contains("Accepted"))

        // A key the server does not know, then the one it does, then the step.
        let credentials = TestCredentials(keys: [.generateEd25519(comment: ""), steps.clientKey], knownHosts: knownHosts)
        let repository = try await Repository.clone(from: steps.url(remote), to: local, credentials: credentials)
        #expect(try git(["rev-parse", "HEAD"], in: local) == (try git(["rev-parse", "main"], in: remote)))
        #expect(steps.log.contains("Accepted keyboard-interactive/pam for \(user)"))

        try git(["config", "user.name", "Local"], in: local)
        try git(["config", "user.email", "local@example.com"], in: local)
        try "steps\n".write(to: local.appending(path: "steps.txt"), atomically: true, encoding: .utf8)
        try git(["add", "steps.txt"], in: local)
        try git(["commit", "--quiet", "-m", "In two steps"], in: local)
        _ = try await repository.push(credentials: credentials)
        #expect(try git(["rev-parse", "main"], in: remote) == (try git(["rev-parse", "HEAD"], in: local)))
        try await repository.fetch(credentials: credentials)
    }

    /// The second step asks for the account's password. Wye has nowhere to
    /// ask the user, so the login ends, and the error has the question.
    @Test(.enabled(
        if: LocalSSHServer.pamModules("sshd").contains("pam_opendirectory.so"),
        "This machine's PAM service for sshd does not ask for a password."
    ))
    func aSecondStepThatAsksAQuestionEndsTheLogin() async throws {
        defer { finish() }
        let steps = try LocalSSHServer(options: LocalSSHServer.steps("publickey,keyboard-interactive", pam: "sshd"))
        defer { steps.stop() }
        try knownHosts.trust(steps.presentedHostKey)
        let credentials = TestCredentials(keys: [steps.clientKey], knownHosts: knownHosts)
        let local = work.url.appending(path: "asked")
        await #expect(throws: RemoteError.sshQuestionAsked(host: "127.0.0.1", question: "Password")) {
            _ = try await Repository.clone(from: steps.url(remote), to: local, credentials: credentials)
        }
        #expect(!FileManager.default.fileExists(atPath: local.path))
        #expect(!steps.log.contains("Accepted"))
    }

    /// The second step asks nothing and fails, as an account turned off
    /// would have it: the key was right, and the server refused all the same.
    @Test(.enabled(
        if: LocalSSHServer.pamModules("other") == ["pam_deny.so"],
        "This machine has no PAM service that turns everyone away."
    ))
    func aSecondStepTheServerFailsIsALoginRefused() async throws {
        defer { finish() }
        let steps = try LocalSSHServer(options: LocalSSHServer.steps("publickey,keyboard-interactive", pam: "other"))
        defer { steps.stop() }
        try knownHosts.trust(steps.presentedHostKey)
        let credentials = TestCredentials(keys: [steps.clientKey], knownHosts: knownHosts)
        await #expect(throws: RemoteError.sshLoginRefused(host: "127.0.0.1")) {
            _ = try await Repository.clone(
                from: steps.url(remote), to: work.url.appending(path: "refused"), credentials: credentials
            )
        }
        #expect(!steps.log.contains("Accepted"))
    }

    /// A server that takes no keys: its one step is the second one, which
    /// Wye does only after a key. It is said to take no keys, as before.
    @Test(.enabled(
        if: LocalSSHServer.pamModules("other") == ["pam_deny.so"],
        "This machine has no PAM service that turns everyone away."
    ))
    func aServerThatTakesNoKeysIsNotAnswered() async throws {
        defer { finish() }
        let keyless = try LocalSSHServer(options: LocalSSHServer.steps("keyboard-interactive", pam: "other"))
        defer { keyless.stop() }
        try knownHosts.trust(keyless.presentedHostKey)
        let credentials = TestCredentials(keys: [keyless.clientKey], knownHosts: knownHosts)
        await #expect(throws: RemoteError.sshKeysNotAccepted(host: "127.0.0.1")) {
            _ = try await Repository.clone(
                from: keyless.url(remote), to: work.url.appending(path: "keyless"), credentials: credentials
            )
        }
    }

    @Test func whatTheServerSaysIsTheError() async throws {
        defer { finish() }
        try trustServer()
        let missing = work.url.appending(path: "missing.git")
        await #expect {
            _ = try await clone(into: "missing", url: server.url(missing))
        } throws: { error in
            guard case RemoteError.remoteCommandFailed(_, let message) = error else { return false }
            return message.contains("does not appear to be a git repository")
        }
    }

    // MARK: Key exchange

    /// Each key exchange Wye asks for, with a server that takes no other.
    /// For the hybrid one this is Wye's side of it against OpenSSH's: the
    /// keys the two arrive at are the same only if every step of it is.
    @Test(arguments: LocalSSHServer.keyExchanges)
    func eachKeyExchangeWorks(_ algorithm: String) async throws {
        defer { finish() }
        let only = try LocalSSHServer(options: ["KexAlgorithms \(algorithm)", "LogLevel DEBUG1"])
        defer { only.stop() }
        try knownHosts.trust(only.presentedHostKey)
        let credentials = TestCredentials(keys: [only.clientKey], knownHosts: knownHosts)
        let local = work.url.appending(path: "local")

        let repository = try await Repository.clone(from: only.url(remote), to: local, credentials: credentials)
        #expect(try git(["rev-parse", "HEAD"], in: local) == (try git(["rev-parse", "main"], in: remote)))
        try git(["config", "user.name", "Local"], in: local)
        try git(["config", "user.email", "local@example.com"], in: local)
        try randomData(count: 256 << 10).write(to: local.appending(path: "random.bin"))
        try git(["add", "random.bin"], in: local)
        try git(["commit", "--quiet", "-m", "Over \(algorithm)"], in: local)
        _ = try await repository.push(credentials: credentials)
        #expect(try git(["rev-parse", "main"], in: remote) == (try git(["rev-parse", "HEAD"], in: local)))

        let used = only.keyExchangesUsed
        #expect(!used.isEmpty)
        #expect(used.allSatisfy { $0 == algorithm })
    }

    /// A server that has the hybrid key exchange is asked for it, wherever
    /// it puts it in its own list.
    @Test(.enabled(
        if: LocalSSHServer.keyExchanges.contains("mlkem768x25519-sha256"),
        "This machine's OpenSSH does not have the hybrid key exchange."
    ))
    func theHybridKeyExchangeIsPreferred() async throws {
        defer { finish() }
        // The second is a server left to its own list.
        for offered in ["curve25519-sha256,ecdh-sha2-nistp384,mlkem768x25519-sha256", nil] {
            let expected = "mlkem768x25519-sha256"
            let server = try LocalSSHServer(options: (offered.map { ["KexAlgorithms \($0)"] } ?? []) + ["LogLevel DEBUG1"])
            defer { server.stop() }
            try knownHosts.trust(server.presentedHostKey)
            let credentials = TestCredentials(keys: [server.clientKey], knownHosts: knownHosts)
            let local = work.url.appending(path: "preferred-\(server.port)")
            _ = try await Repository.clone(from: server.url(remote), to: local, credentials: credentials)
            #expect(server.keyExchangesUsed == [expected])
        }
    }

    // MARK: Fetch, pull, push

    @Test func clonesFetchesPullsAndPushes() async throws {
        defer { finish() }
        try trustServer()
        let repository = try await clone(into: "local")
        let local = work.url.appending(path: "local")
        try git(["config", "user.name", "Local"], in: local)
        try git(["config", "user.email", "local@example.com"], in: local)

        // Someone else pushes a commit to the server's repository.
        let other = work.url.appending(path: "other")
        try git(["clone", "--quiet", remote.path, other.path], in: work.url)
        try "two\n".write(to: other.appending(path: "b.txt"), atomically: true, encoding: .utf8)
        try git(["add", "b.txt"], in: other)
        try git(["-c", "user.name=O", "-c", "user.email=o@example.com", "commit", "--quiet", "-m", "Second"], in: other)
        try git(["push", "--quiet", "origin", "main"], in: other)
        let theirs = try git(["rev-parse", "HEAD"], in: other)

        try await repository.fetch(credentials: credentials())
        #expect(try git(["rev-parse", "origin/main"], in: local) == theirs)

        let pulled = try await repository.pull(credentials: credentials())
        #expect(pulled == .fastForwarded(to: OID(hex: theirs)!))
        #expect(try git(["rev-parse", "HEAD"], in: local) == theirs)

        try "three\n".write(to: local.appending(path: "c.txt"), atomically: true, encoding: .utf8)
        try git(["add", "c.txt"], in: local)
        try git(["commit", "--quiet", "-m", "Third"], in: local)
        let ours = try git(["rev-parse", "HEAD"], in: local)
        let pushed = try await repository.push(credentials: credentials())
        #expect(pushed.reference == "refs/heads/main")
        #expect(try git(["rev-parse", "main"], in: remote) == ours)
    }

    /// A server whose only host key is RSA, and a user whose key is: the
    /// host key is checked and the login signed with `rsa-sha2-512`.
    @Test func rsaHostAndUserKeysWork() async throws {
        defer { finish() }
        let rsa = try LocalSSHServer(hostKey: ["-t", "rsa", "-b", "3072"], clientKey: ["-t", "rsa", "-b", "2048"])
        defer { rsa.stop() }
        #expect(rsa.hostKey.kind == .rsa)
        #expect(rsa.clientKey.kind == .rsa)
        let credentials = TestCredentials(keys: [rsa.clientKey], knownHosts: knownHosts)
        let local = work.url.appending(path: "rsa")

        await #expect(throws: RemoteError.unknownHostKey(rsa.presentedHostKey)) {
            _ = try await Repository.clone(from: rsa.url(remote), to: local, credentials: credentials)
        }
        #expect(rsa.presentedHostKey.fingerprint == (try rsa.folder.fingerprint("host_key.pub")))
        try knownHosts.trust(rsa.presentedHostKey)

        // Another RSA key is turned away; the right one gets in.
        let user = rsa.user
        await #expect(throws: RemoteError.sshKeysRejected(host: "127.0.0.1", username: user)) {
            let stranger = TestCredentials(keys: [.generate(.rsa, rsaLength: 3072, comment: "")], knownHosts: knownHosts)
            _ = try await Repository.clone(from: rsa.url(remote), to: local, credentials: stranger)
        }
        let repository = try await Repository.clone(from: rsa.url(remote), to: local, credentials: credentials)
        try git(["config", "user.name", "Local"], in: local)
        try git(["config", "user.email", "local@example.com"], in: local)
        try "rsa\n".write(to: local.appending(path: "rsa.txt"), atomically: true, encoding: .utf8)
        try git(["add", "rsa.txt"], in: local)
        try git(["commit", "--quiet", "-m", "Over RSA"], in: local)
        _ = try await repository.push(credentials: credentials)
        #expect(try git(["rev-parse", "main"], in: remote) == (try git(["rev-parse", "HEAD"], in: local)))
        try await repository.fetch(credentials: credentials)

        // The same key under another host key of its kind is a mismatch.
        let other = SSHPrivateKey.generate(.rsa, rsaLength: 3072, comment: "").publicKey
        try knownHosts.trust(SSHHostKey(host: "127.0.0.1", port: rsa.port, publicKey: other))
        await #expect(throws: RemoteError.hostKeyChanged(rsa.presentedHostKey, known: other)) {
            try await repository.fetch(credentials: credentials)
        }
    }

    /// Over a network a fetch's tags come along with the commits it brings,
    /// so a tag made later on a commit fetched before needs a second round,
    /// as git makes one.
    @Test func aFetchFollowsTagsOnCommitsAlreadyHere() async throws {
        defer { finish() }
        try trustServer()
        let repository = try await clone(into: "local")
        let local = work.url.appending(path: "local")

        // Someone else tags the commit already here, and one no branch holds.
        let other = work.url.appending(path: "other")
        try git(["clone", "--quiet", remote.path, other.path], in: work.url)
        let identity = ["-c", "user.name=O", "-c", "user.email=o@example.com"]
        try git(identity + ["tag", "-a", "-m", "Release", "v1"], in: other)
        try git(["tag", "light"], in: other)
        try git(identity + ["commit", "--quiet", "--allow-empty", "-m", "Tagged only"], in: other)
        try git(identity + ["tag", "-a", "-m", "Loose", "loose"], in: other)
        try git(["push", "--quiet", "origin", "v1", "light", "loose"], in: other)

        try await repository.fetch(credentials: credentials())
        #expect(try git(["tag", "--list"], in: local).split(separator: "\n") == ["light", "v1"])
        #expect(try git(["rev-parse", "v1"], in: local) == (try git(["rev-parse", "v1"], in: remote)))
        // Fetched as `.none`, none come.
        try git(["tag", "-d", "v1", "light"], in: local)
        try await repository.fetch(tags: .none, credentials: credentials())
        #expect(try git(["tag", "--list"], in: local).isEmpty)
        // A pull follows them as a fetch does.
        _ = try await repository.pull(credentials: credentials())
        #expect(try git(["tag", "--list"], in: local).split(separator: "\n") == ["light", "v1"])
    }

    @Test func scpLikeAddressesWork() async throws {
        defer { finish() }
        try trustServer()
        _ = try await clone(into: "scp", url: "\(server.user)@[127.0.0.1:\(server.port)]:\(remote.path)")
        #expect(try git(["rev-parse", "HEAD"], in: work.url.appending(path: "scp"))
                == (try git(["rev-parse", "main"], in: remote)))
    }

    /// A push of several megabytes of data that does not compress, more than
    /// the SSH window holds, arrives intact.
    @Test func aPushBiggerThanTheWindowArrivesIntact() async throws {
        defer { finish() }
        try trustServer()
        let repository = try await clone(into: "big")
        let local = work.url.appending(path: "big")
        for index in 0..<3 {
            try randomData(count: 3 << 20).write(to: local.appending(path: "random-\(index).bin"))
        }
        try git(["add", "."], in: local)
        try git(["-c", "user.name=L", "-c", "user.email=l@example.com", "commit", "--quiet", "-m", "Big"], in: local)
        let ours = try git(["rev-parse", "HEAD"], in: local)

        try await repository.push(credentials: credentials())
        #expect(try git(["rev-parse", "main"], in: remote) == ours)
        try git(["fsck", "--full", "--strict"], in: remote)
        #expect(try git(["rev-parse", "main:random-2.bin"], in: remote)
                == (try git(["rev-parse", "HEAD:random-2.bin"], in: local)))

        // And back again: a fresh clone of it over SSH.
        _ = try await clone(into: "big-again")
        let again = work.url.appending(path: "big-again")
        #expect(try git(["rev-parse", "HEAD"], in: again) == ours)
        #expect(try Data(contentsOf: again.appending(path: "random-1.bin"))
                == (try Data(contentsOf: local.appending(path: "random-1.bin"))))
        try git(["fsck", "--full"], in: again)
    }

    @Test func aCloneCanBeCancelledPartWay() async throws {
        defer { finish() }
        try trustServer()
        // Enough that the transfer is still going when it is cancelled.
        let seed = work.url.appending(path: "large-seed")
        try git(["clone", "--quiet", remote.path, seed.path], in: work.url)
        for index in 0..<48 {
            try randomData(count: 512 << 10).write(to: seed.appending(path: "blob-\(index).bin"))
        }
        try git(["add", "."], in: seed)
        try git(["-c", "user.name=S", "-c", "user.email=s@example.com", "commit", "--quiet", "-m", "Large"], in: seed)
        try git(["push", "--quiet", "origin", "main"], in: seed)

        let transfer = Transfer()
        let destination = work.url.appending(path: "cancelled")
        let watcher = Task(priority: .high) {
            for await progress in transfer.progress where progress.phase == .receivingObjects && progress.completed < progress.total {
                transfer.cancel()
                return ContinuousClock.now as ContinuousClock.Instant?
            }
            return nil
        }
        await #expect(throws: CancellationError.self) {
            _ = try await Repository.clone(
                from: server.url(remote), to: destination, credentials: credentials(), transfer: transfer
            )
        }
        let cancelledAt = try #require(await watcher.value)
        // It stops soon after, not at the end of the transfer.
        #expect(ContinuousClock.now - cancelledAt < .seconds(5))
        #expect(!FileManager.default.fileExists(atPath: destination.appending(path: ".git").path))
    }
}
