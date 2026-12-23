import Foundation

public struct Paths: Sendable {
    public let home: URL
    public let root: URL
    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser, root: URL? = nil) {
        self.home = home
        self.root = root ?? home.appending(path: ".claude-switcher")
    }

    public var stateFile: URL { root.appending(path: "state.json") }
    public var usageFile: URL { root.appending(path: "usage.json") }
    /// Goes on PATH, so it holds only the `claude` launcher.
    public var bin: URL { root.appending(path: "bin") }
    public var launcher: URL { bin.appending(path: "claude") }
    public var linkCatcher: URL { root.appending(path: "libexec/catch-link") }
    public var activeConfigDir: URL { root.appending(path: "active/config-dir") }
    public var activeGitHubUser: URL { root.appending(path: "active/github-user") }
    /// An empty folder to run `claude` in, so no project's settings apply.
    public var workDir: URL { root.appending(path: "work") }
    public var defaultConfigDir: URL { home.appending(path: ".claude") }
    public var zshrc: URL { home.appending(path: ".zshrc") }

    public var profiles: URL { root.appending(path: "profiles") }
    public var defaultDesktopDir: URL { home.appending(path: "Library/Application Support/Claude") }

    /// nil means Claude's standard folder: the variable or switch is then left out.
    public func cliDir(_ account: Account) -> URL? { account.cliFolder.map { profiles.appending(path: "\($0)/cli") } }
    public func desktopDir(_ account: Account) -> URL? { account.desktopFolder.map { profiles.appending(path: "\($0)/desktop") } }

    /// Claude Code's own settings file for an account. The standard one sits beside ~/.claude, not in it.
    public func cliConfigFile(_ account: Account) -> URL {
        cliDir(account)?.appending(path: ".claude.json") ?? home.appending(path: ".claude.json")
    }
    public func desktopConfigFile(_ account: Account) -> URL {
        (desktopDir(account) ?? defaultDesktopDir).appending(path: "config.json")
    }
}

public struct Store: Sendable {
    public let paths: Paths
    public init(paths: Paths) { self.paths = paths }

    public func load() throws -> AppState? {
        guard FileManager.default.fileExists(atPath: paths.stateFile.path) else { return nil }
        return try JSONDecoder().decode(AppState.self, from: Data(contentsOf: paths.stateFile))
    }

    public func save(_ state: AppState) throws {
        try makePrivateDir(paths.root)
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        try e.encode(state).write(to: paths.stateFile, options: .atomic)
    }

    public func loadUsage() -> [String: Usage] {
        (try? JSONDecoder().decode([String: Usage].self, from: Data(contentsOf: paths.usageFile))) ?? [:]
    }

    public func saveUsage(_ usage: [String: Usage]) {
        try? JSONEncoder().encode(usage).write(to: paths.usageFile, options: .atomic)
    }

    public func makePrivateDir(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
    }

    /// Makes an account's folders. Plugins and MCP servers are deliberately left out, so each account has its own.
    public func createProfile(_ account: Account, shareSkills: Bool) throws {
        if let desktop = paths.desktopDir(account) { try makePrivateDir(desktop) }
        guard let cli = paths.cliDir(account) else { return }
        try makePrivateDir(cli)
        let fm = FileManager.default
        let settings = cli.appending(path: "settings.json")
        if !fm.fileExists(atPath: settings.path),
           let data = try? Data(contentsOf: paths.defaultConfigDir.appending(path: "settings.json")),
           let seeded = Self.seedSettings(data) {
            try seeded.write(to: settings, options: .atomic)
        }
        try setSharing(account, on: shareSkills)
    }

    /// Copies preferences only. `env` may hold secrets, and plugins and hooks belong to one account.
    static func seedSettings(_ data: Data) -> Data? {
        guard var s = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        for key in ["env", "enabledPlugins", "extraKnownMarketplaces", "hooks", "apiKeyHelper",
                    "enabledMcpjsonServers", "disabledMcpjsonServers", "enableAllProjectMcpServers"] {
            s.removeValue(forKey: key)
        }
        return try? JSONSerialization.data(withJSONObject: s, options: [.prettyPrinted, .sortedKeys])
    }

    static let sharedItems = ["skills", "agents", "CLAUDE.md"]

    /// Links or unlinks skills, agents and CLAUDE.md. Only ever removes links it made, never real files.
    public func setSharing(_ account: Account, on: Bool) throws {
        guard let cli = paths.cliDir(account) else { return }
        let fm = FileManager.default
        for item in Self.sharedItems {
            let source = paths.defaultConfigDir.appending(path: item)
            let link = cli.appending(path: item)
            let target = try? fm.destinationOfSymbolicLink(atPath: link.path)
            if on {
                guard target == nil, !fm.fileExists(atPath: link.path), fm.fileExists(atPath: source.path) else { continue }
                try fm.createSymbolicLink(at: link, withDestinationURL: source)
            } else if target == source.path {
                try fm.removeItem(at: link)
            }
        }
    }

    /// Moves an account's own folders to the Trash. Claude's standard folders are never touched.
    public func trashProfile(_ account: Account) throws {
        let fm = FileManager.default
        for dir in [paths.cliDir(account), paths.desktopDir(account)].compactMap({ $0 }) where fm.fileExists(atPath: dir.path) {
            try fm.trashItem(at: dir, resultingItemURL: nil)
            let parent = dir.deletingLastPathComponent()
            let left = try fm.contentsOfDirectory(atPath: parent.path).filter { $0 != ".DS_Store" }
            if left.isEmpty { try fm.removeItem(at: parent) }
        }
    }

    /// Moves everything this app keeps to the Trash, including the folders of added accounts. Returns where it went.
    public func trashEverything() throws -> URL? {
        guard FileManager.default.fileExists(atPath: paths.root.path) else { return nil }
        var result: NSURL?
        try FileManager.default.trashItem(at: paths.root, resultingItemURL: &result)
        return result as URL?
    }

    /// The launcher reads these on every start, so a switch applies to the next `claude` in any terminal.
    /// nil goes back to Claude's standard folder.
    public func activateCLI(_ account: Account?) throws {
        try makePrivateDir(paths.activeConfigDir.deletingLastPathComponent())
        try Data((account?.githubUser ?? "").utf8).write(to: paths.activeGitHubUser, options: .atomic)
        try Data((account.flatMap(paths.cliDir)?.path ?? "").utf8).write(to: paths.activeConfigDir, options: .atomic)
    }
}
