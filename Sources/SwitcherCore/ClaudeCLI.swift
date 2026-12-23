import Foundation

public struct ToolError: LocalizedError, Equatable, Sendable {
    public var message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

public struct CLIStatus: Equatable, Sendable {
    public var loggedIn: Bool
    public var email: String?
    public var plan: String?
    public init(loggedIn: Bool, email: String? = nil, plan: String? = nil) {
        self.loggedIn = loggedIn; self.email = email; self.plan = plan
    }
}

/// Talks to Claude only through the official `claude` command. It never opens the Keychain or a credentials file.
public struct ClaudeCLI: Sendable {
    public let paths: Paths
    public init(paths: Paths) { self.paths = paths }

    static func find(_ tool: String, _ home: URL) -> URL? {
        [home.appending(path: ".local/bin"), URL(filePath: "/opt/homebrew/bin"), URL(filePath: "/usr/local/bin")]
            .map { $0.appending(path: tool) }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    public var executable: URL? { Self.find("claude", paths.home) }

    /// Built from scratch, so a token or folder set where the app was started cannot leak into another account.
    public func environment(for account: Account) -> [String: String] {
        var env = ["HOME": paths.home.path, "USER": NSUserName(), "TERM": "dumb", "LANG": "en_US.UTF-8",
                   "PATH": "\(paths.home.path)/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"]
        if let tmp = ProcessInfo.processInfo.environment["TMPDIR"] { env["TMPDIR"] = tmp }
        if let dir = paths.cliDir(account) { env["CLAUDE_CONFIG_DIR"] = dir.path }
        return env
    }

    /// For example "2.1.5". nil when Claude Code isn't installed.
    public func version() async -> String? {
        let any = Account.standard(name: "", color: .purple)
        guard let out = try? await run(any, ["--version"], timeout: 15), out.code == 0 else { return nil }
        return String(decoding: out.stdout, as: UTF8.self).split(separator: " ").first.map(String.init)
    }

    public func status(_ account: Account) async throws -> CLIStatus {
        let out = try await run(account, ["auth", "status", "--json"], timeout: 20)
        return try Self.parseStatus(out.stdout)
    }

    static func parseStatus(_ data: Data) throws -> CLIStatus {
        guard let j = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let on = j["loggedIn"] as? Bool else { throw ToolError("Claude Code gave an unexpected sign-in status.") }
        return CLIStatus(loggedIn: on, email: j["email"] as? String, plan: j["subscriptionType"] as? String)
    }

    public func usage(_ account: Account, now: Date = Date()) async throws -> Usage {
        let out = try await run(account, ["-p", "/usage", "--output-format", "json", "--no-session-persistence",
                                          "--strict-mcp-config", "--setting-sources", ""], timeout: 45)
        guard let j = (try? JSONSerialization.jsonObject(with: out.stdout)) as? [String: Any],
              let text = j["result"] as? String, let usage = UsageParser.parse(text, now: now) else {
            throw ToolError("Usage is unavailable right now.")
        }
        return usage
    }

    public func logout(_ account: Account) async throws {
        try await checked(account, ["auth", "logout"], timeout: 30)
    }

    // MARK: MCP servers and plugins

    public func addMCP(_ server: MCPServer, values: [String: String], to account: Account) async throws {
        // The definition goes in through standard input, so a key in it never shows in the process list.
        try await checked(account, ["mcp", "add-json", "--scope", "user", server.name, "-"], input: server.json(values: values), timeout: 30)
    }

    public func removeMCP(_ name: String, from account: Account) async throws {
        try await checked(account, ["mcp", "remove", "--scope", "user", name], timeout: 30)
    }

    public func plugins(_ account: Account) async throws -> [Plugin] {
        try Plugin.parse(await checked(account, ["plugin", "list", "--json"], timeout: 30))
    }

    public func setPlugin(_ id: String, on: Bool, for account: Account, others: [Account]) async throws {
        let installed = try await plugins(account)
        if installed.contains(where: { $0.id == id }) {
            try await checked(account, ["plugin", on ? "enable" : "disable", "--scope", "user", id], timeout: 60)
            return
        }
        guard on else { return }
        let market = Plugin(id: id, enabled: false, hasMCP: false).marketplace
        let known = { (a: Account) in (paths.cliDir(a) ?? paths.defaultConfigDir).appending(path: "plugins/known_marketplaces.json") }
        if Plugin.source(of: market, in: known(account)) == nil {
            guard let source = others.lazy.compactMap({ Plugin.source(of: market, in: known($0)) }).first else {
                throw ToolError("The \(market) marketplace isn't set up for this account.")
            }
            try await checked(account, ["plugin", "marketplace", "add", source], timeout: 120)
        }
        try await checked(account, ["plugin", "install", "--scope", "user", id], timeout: 120)
    }

    @discardableResult
    private func checked(_ account: Account, _ args: [String], input: Data? = nil, timeout: TimeInterval) async throws -> Data {
        let out = try await run(account, args, input: input, timeout: timeout)
        guard out.code == 0 else {
            let text = String(decoding: out.stderr.isEmpty ? out.stdout : out.stderr, as: UTF8.self)
            let line = text.split(whereSeparator: \.isNewline).last.map(String.init) ?? "Claude Code reported an error."
            throw ToolError(line)
        }
        return out.stdout
    }

    private func run(_ account: Account, _ args: [String], input: Data? = nil, timeout: TimeInterval) async throws -> Command.Output {
        guard let exe = executable else { throw ToolError("Claude Code isn't installed.") }
        try FileManager.default.createDirectory(at: paths.workDir, withIntermediateDirectories: true)
        return try await Command.run(exe, args, environment: environment(for: account), directory: paths.workDir, input: input, timeout: timeout)
    }
}

public enum GitHubCLI {
    public static func users(home: URL = FileManager.default.homeDirectoryForCurrentUser) async -> [String] {
        guard let gh = ClaudeCLI.find("gh", home) else { return [] }
        let env = ["HOME": home.path, "USER": NSUserName(), "PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"]
        guard let out = try? await Command.run(gh, ["auth", "status", "--json", "hosts"], environment: env,
                                               directory: home, timeout: 20) else { return [] }
        return parse(out.stdout)
    }

    static func parse(_ data: Data) -> [String] {
        guard let j = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let hosts = j["hosts"] as? [String: [[String: Any]]] else { return [] }
        return (hosts["github.com"] ?? []).filter { $0["state"] as? String == "success" }
            .compactMap { $0["login"] as? String }
    }
}

public enum Command {
    public struct Output: Sendable { public var code: Int32; public var stdout: Data; public var stderr: Data }

    /// Collects one pipe on its own thread, so a full one can't block the other.
    private final class Reader: @unchecked Sendable {
        private var data = Data()
        private let done = DispatchSemaphore(value: 0)
        init(_ pipe: Pipe) {
            DispatchQueue.global(qos: .utility).async {
                self.data = pipe.fileHandleForReading.readDataToEndOfFile()
                self.done.signal()
            }
        }
        func wait() -> Data { done.wait(); return data }
    }

    public static func run(_ exe: URL, _ args: [String], environment: [String: String], directory: URL,
                           input: Data? = nil, timeout: TimeInterval) async throws -> Output {
        try await withCheckedThrowingContinuation { done in
            DispatchQueue.global(qos: .utility).async {
                let p = Process()
                p.executableURL = exe
                p.arguments = args
                p.environment = environment
                p.currentDirectoryURL = directory
                let (out, err, inp) = (Pipe(), Pipe(), Pipe())
                p.standardOutput = out
                p.standardError = err
                if input != nil { p.standardInput = inp } else { p.standardInput = FileHandle.nullDevice }
                do { try p.run() } catch { return done.resume(throwing: error) }
                let timer = DispatchWorkItem { if p.isRunning { p.terminate() } }
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timer)
                let (o, e) = (Reader(out), Reader(err))
                if let input {
                    // Definitions are far smaller than a pipe's buffer, so this can't block.
                    try? inp.fileHandleForWriting.write(contentsOf: input)
                    try? inp.fileHandleForWriting.close()
                }
                let (stdout, stderr) = (o.wait(), e.wait())
                p.waitUntilExit()
                timer.cancel()
                if p.terminationReason == .uncaughtSignal {
                    done.resume(throwing: ToolError("\(exe.lastPathComponent) took too long to answer."))
                } else {
                    done.resume(returning: Output(code: p.terminationStatus, stdout: stdout, stderr: stderr))
                }
            }
        }
    }
}
