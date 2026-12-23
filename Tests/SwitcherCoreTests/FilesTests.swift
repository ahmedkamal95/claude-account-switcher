import Foundation
import Testing
@testable import SwitcherCore

/// Every test gets its own throwaway home folder, so nothing real is touched.
final class Sandbox {
    let home: URL
    let paths: Paths
    let store: Store
    let fm = FileManager.default
    let work = Account.standard(id: "w", name: "Work", color: .purple, githubUser: "work-gh")
    let personal = Account(id: "p", name: "Personal", color: .teal, githubUser: "home-gh")

    init() throws {
        home = fm.temporaryDirectory.appending(path: "switcher test \(UUID().uuidString)")
        paths = Paths(home: home); store = Store(paths: paths)
        try fm.createDirectory(at: home, withIntermediateDirectories: true)
    }
    deinit { try? fm.removeItem(at: home) }

    func write(_ path: String, _ text: String, executable: Bool = false) throws {
        let u = home.appending(path: path)
        try fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: u)
        if executable { try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: u.path) }
    }
    func read(_ path: String) throws -> String { try String(contentsOf: home.appending(path: path), encoding: .utf8) }

    func installFakes() throws {
        try write(".local/bin/claude", "#!/bin/sh\necho \"dir=${CLAUDE_CONFIG_DIR:-none} gh=${GH_TOKEN:-none} mcp=${GITHUB_PERSONAL_ACCESS_TOKEN:-none} args=$*\"\n", executable: true)
        try write(".local/bin/gh", "#!/bin/sh\nfor u; do :; done\n[ \"$u\" = missing ] && exit 1\necho \"token-of-$u\"\n", executable: true)
        try Launcher.install(paths: paths, store: store)
    }
    func launch(_ args: [String] = [], env extra: [String: String] = [:]) async throws -> String {
        var env = ["HOME": home.path, "PATH": "\(paths.bin.path):\(home.path)/.local/bin:/usr/bin:/bin"]
        env.merge(extra) { $1 }
        let out = try await Command.run(paths.launcher, args, environment: env, directory: home, timeout: 10)
        return String(decoding: out.stdout, as: UTF8.self).trimmingCharacters(in: .newlines)
    }
}

@Suite struct LauncherTests {
    @Test func eachAccountGetsItsOwnFolderAndGitHub() async throws {
        let s = try Sandbox(); try s.installFakes(); try s.store.createProfile(s.personal, shareSkills: false)
        try s.store.activateCLI(s.work)
        #expect(try await s.launch(["-p", "hi there"]) == "dir=none gh=token-of-work-gh mcp=token-of-work-gh args=-p hi there")
        try s.store.activateCLI(s.personal)
        let dir = s.paths.cliDir(s.personal)!.path
        #expect(try await s.launch() == "dir=\(dir) gh=token-of-home-gh mcp=token-of-home-gh args=")
    }

    @Test func neverUsesAnotherAccountsGitHubToken() async throws {
        let s = try Sandbox(); try s.installFakes()
        var a = s.work; a.githubUser = "missing"; try s.store.activateCLI(a)
        #expect(try await s.launch(env: ["GH_TOKEN": "other", "GITHUB_PERSONAL_ACCESS_TOKEN": "other"]) == "dir=none gh=none mcp=none args=")
    }

    @Test func noGitHubChoiceLeavesTheEnvironmentAlone() async throws {
        let s = try Sandbox(); try s.installFakes()
        var a = s.work; a.githubUser = nil; try s.store.activateCLI(a)
        #expect(try await s.launch(env: ["GH_TOKEN": "mine"]).contains("gh=mine"))
    }

    @Test func aFolderChosenByHandWins() async throws {
        let s = try Sandbox(); try s.installFakes(); try s.store.createProfile(s.personal, shareSkills: false)
        try s.store.activateCLI(s.personal)
        #expect(try await s.launch(env: ["CLAUDE_CONFIG_DIR": "/x"]) == "dir=/x gh=none mcp=none args=")
    }

    @Test func missingFolderStopsInsteadOfUsingAnotherAccount() async throws {
        let s = try Sandbox(); try s.installFakes(); try s.store.activateCLI(s.personal)
        #expect(try await s.launch() == "")
    }

    @Test func worksBeforeAnythingIsActivated() async throws {
        let s = try Sandbox(); try s.installFakes()
        #expect(try await s.launch() == "dir=none gh=none mcp=none args=")
    }

    @Test func linkCatcherSavesTheLink() async throws {
        let s = try Sandbox(); try s.installFakes()
        let file = s.home.appending(path: "link")
        _ = try await Command.run(s.paths.linkCatcher, ["https://claude.com/x?a=1&b=2"],
                                  environment: ["CLAUDE_SWITCHER_LINK_FILE": file.path, "PATH": "/usr/bin:/bin"],
                                  directory: s.home, timeout: 5)
        #expect(try s.read("link") == "https://claude.com/x?a=1&b=2")
    }
}

@Suite struct ProfileTests {
    @Test func newProfileLeavesOutPluginsAndSecrets() throws {
        let s = try Sandbox()
        try s.write(".claude/settings.json", #"{"theme":"dark","env":{"KEY":"secret"},"enabledPlugins":{"github":true},"hooks":{}}"#)
        try s.write(".claude/skills/a/SKILL.md", "x")
        try s.store.createProfile(s.personal, shareSkills: true)
        let seeded = try s.read(".claude-switcher/profiles/p/cli/settings.json")
        #expect(seeded.contains("dark")); #expect(!seeded.contains("secret")); #expect(!seeded.contains("github"))
        #expect(try s.read(".claude-switcher/profiles/p/cli/skills/a/SKILL.md") == "x")
        let mode = try s.fm.attributesOfItem(atPath: s.paths.cliDir(s.personal)!.path)[.posixPermissions] as? Int
        #expect(mode == 0o700)
    }

    @Test func sharingNeverDeletesRealFiles() throws {
        let s = try Sandbox()
        try s.write(".claude/skills/a", "shared")
        try s.write(".claude-switcher/profiles/p/cli/agents/own", "keep")
        try s.write(".claude/agents/b", "shared")
        try s.store.createProfile(s.personal, shareSkills: true)
        #expect(try s.read(".claude-switcher/profiles/p/cli/agents/own") == "keep")
        try s.store.setSharing(s.personal, on: false)
        #expect(try s.read(".claude/skills/a") == "shared")
        #expect(try s.read(".claude-switcher/profiles/p/cli/agents/own") == "keep")
        #expect(!s.fm.fileExists(atPath: s.paths.cliDir(s.personal)!.appending(path: "skills").path))
    }

    @Test func defaultAccountUsesStandardFolders() throws {
        let s = try Sandbox()
        #expect(s.paths.cliDir(s.work) == nil); #expect(s.paths.desktopDir(s.work) == nil)
        #expect(ClaudeCLI(paths: s.paths).environment(for: s.work)["CLAUDE_CONFIG_DIR"] == nil)
        try s.write(".claude/x", "keep"); try s.store.trashProfile(s.work)
        #expect(try s.read(".claude/x") == "keep")
    }

    @Test func aNewInstallHasNoAccounts() throws {
        let s = try Sandbox(); var st = AppState()
        #expect(st.accounts.isEmpty); #expect(st.account(st.cliAccountID) == nil)
        try s.store.save(st); #expect(try s.store.load() == st)
        st.add(s.personal); #expect(st.cliAccountID == "p" && st.desktopAccountID == "p")
    }

    @Test func trashEverythingLeavesClaudeAlone() throws {
        let s = try Sandbox(); try s.write(".claude/x", "keep"); try s.write(".claude.json", "{}")
        #expect(try s.store.trashEverything() == nil)
        try s.store.createProfile(s.personal, shareSkills: true); try s.store.save(AppState(firstAccount: s.personal))
        let gone = try s.store.trashEverything()
        defer { if let gone { try? s.fm.removeItem(at: gone) } }
        #expect(!s.fm.fileExists(atPath: s.paths.root.path)); #expect(try s.store.load() == nil)
        #expect(try s.read(".claude/x") == "keep"); #expect(try s.read(".claude.json") == "{}")
    }

    @Test func stateRoundTrips() throws {
        let s = try Sandbox()
        #expect(try s.store.load() == nil)
        var st = AppState(firstAccount: s.work); st.accounts.append(s.personal); st.toolbar.display = .ring
        try s.store.save(st)
        #expect(try s.store.load() == st)
    }
}

@Suite struct ShellSetupTests {
    @Test(arguments: ["", "export A=1", "export A=1\n", "a\n\n"]) func onThenOffRestoresTheFile(_ original: String) throws {
        let s = try Sandbox(); try s.write(".zshrc", original)
        try ShellSetup.turnOn(s.paths); try ShellSetup.turnOn(s.paths)
        let on = try s.read(".zshrc")
        #expect(on.hasPrefix(original)); #expect(on.components(separatedBy: ShellSetup.start).count == 2)
        #expect(ShellSetup.isOn(s.paths))
        try ShellSetup.turnOff(s.paths)
        #expect(try s.read(".zshrc").trimmingCharacters(in: .newlines) == original.trimmingCharacters(in: .newlines))
        #expect(!ShellSetup.isOn(s.paths))
    }
    @Test func keepsASymlinkedFile() throws {
        let s = try Sandbox(); try s.write("dotfiles/zshrc", "export A=1\n")
        try s.fm.createSymbolicLink(at: s.paths.zshrc, withDestinationURL: s.home.appending(path: "dotfiles/zshrc"))
        try ShellSetup.turnOn(s.paths)
        #expect(try s.read("dotfiles/zshrc").contains(ShellSetup.start))
        #expect((try? s.fm.destinationOfSymbolicLink(atPath: s.paths.zshrc.path)) != nil)
    }
    @Test func zshPicksTheLauncher() async throws {
        let s = try Sandbox(); try s.installFakes()
        try s.write(".zshrc", "export PATH=\"$HOME/.local/bin:$PATH\"\n"); try ShellSetup.turnOn(s.paths)
        let out = try await Command.run(URL(filePath: "/bin/zsh"), ["-ic", "command -v claude"],
                                        environment: ["HOME": s.home.path, "PATH": "/usr/bin:/bin"], directory: s.home, timeout: 10)
        #expect(String(decoding: out.stdout, as: UTF8.self).contains(s.paths.launcher.path))
    }
}

@Suite struct ReadersTests {
    @Test func everyInstalledBrowserIsOffered() throws {
        let s = try Sandbox(); let support = "Library/Application Support/"
        try s.write(support + "Google/Chrome/Local State", #"{"profile":{"info_cache":{"Profile 1":{"name":"Work"},"Default":{"name":"Me"}}}}"#)
        try s.write(support + "Firefox/profiles.ini", "[Install1]\nDefault=x\n[Profile0]\nName=default-release\nPath=a\n[Profile1]\nName=Work\n[General]\nName=no\n")
        let c = Browsers.choices(installed: [("com.apple.Safari", "Safari"), ("com.google.Chrome", "Chrome"), ("org.mozilla.firefox", "Firefox"),
                                             ("company.thebrowser.dia", "Dia"), ("some.new.browser", "New")], home: s.home)
        #expect(c.map(\.label) == ["Chrome – Me", "Chrome – Work", "Dia", "Firefox – default-release", "Firefox – Work", "New", "Safari"])
        let url = URL(string: "https://a.b/?x=1&y=2")!
        let link = url.absoluteString
        let chrome = Browsers.opening(url, in: c[1], isRunning: true)
        #expect(chrome.arguments == ["-n", "-b", "com.google.Chrome", "--args", "--profile-directory=Profile 1", link] && chrome.choosesProfile)
        // A second Firefox can't share a profile with the open one, so an open Firefox gets the link as it is.
        #expect(Browsers.opening(url, in: c[4], isRunning: false).arguments == ["-n", "-b", "org.mozilla.firefox", "--args", "-P", "Work", link])
        let firefox = Browsers.opening(url, in: c[4], isRunning: true)
        #expect(firefox.arguments == ["-b", "org.mozilla.firefox", link] && !firefox.choosesProfile)
        #expect(Browsers.opening(url, in: c[6], isRunning: true).arguments == ["-b", "com.apple.Safari", link])
        // Dia shows an alert and does nothing when it is started twice.
        let p = BrowserProfile(bundleID: "company.thebrowser.dia", browserName: "Dia", directory: "Profile 1", displayName: "Work", engine: .chromium)
        for running in [true, false] {
            let o = Browsers.opening(url, in: p, isRunning: running)
            #expect(o.tool == "/usr/bin/osascript" && o.arguments.suffix(2) == [link, "Work"] && !o.arguments.contains("-n"))
            #expect(o.fallback == ["-b", "company.thebrowser.dia", link])
        }
        #expect(Browsers.parse(Data("junk".utf8), bundleID: "", name: "").isEmpty)
    }
    @Test func gitHubUsers() {
        let j = #"{"hosts":{"github.com":[{"login":"a","state":"success"},{"login":"b","state":"error"}]}}"#
        #expect(GitHubCLI.parse(Data(j.utf8)) == ["a"])
    }
    @Test func signInStatus() throws {
        #expect(try ClaudeCLI.parseStatus(Data(#"{"loggedIn":true,"email":"a@b.c","subscriptionType":"team"}"#.utf8))
                == CLIStatus(loggedIn: true, email: "a@b.c", plan: "team"))
        #expect(throws: ToolError.self) { try ClaudeCLI.parseStatus(Data("oops".utf8)) }
    }
    @Test func matchesARunningDesktopToItsAccount() throws {
        let s = try Sandbox(); var st = AppState(firstAccount: s.work); st.accounts.append(s.personal)
        let id = { DesktopProfile.accountID(arguments: ["Claude"] + $0, state: st, paths: s.paths) }
        #expect(id([]) == "w")
        #expect(id(DesktopProfile.arguments(s.personal, s.paths)) == "p")
        #expect(id(["--user-data-dir=/elsewhere"]) == nil)
    }
    @Test func readsThisProcessArguments() {
        #expect(DesktopProfile.arguments(of: getpid()) == CommandLine.arguments)
    }
    @Test func slowCommandsAreStopped() async {
        await #expect(throws: ToolError.self) {
            _ = try await Command.run(URL(filePath: "/bin/sleep"), ["20"], environment: [:],
                                      directory: URL(filePath: "/"), timeout: 0.3)
        }
    }
}

@Suite struct IdentityTests {
    let cli = ["w": "uuid-w", "p": "uuid-p"]
    func check(_ uuid: String?, signedIn: Bool = true, cli: [String: String]? = nil) -> DesktopSignIn {
        Identity.check("w", desktop: ["w": .init(accountUUID: uuid, signedIn: signedIn)], cli: cli ?? self.cli)
    }
    @Test func tellsWhoDesktopReallyIs() {
        #expect(check("uuid-w") == .matches)
        #expect(check("uuid-p") == .belongsTo("p"))
        #expect(check("uuid-x") == .someoneElse)
        #expect(check("uuid-x", cli: [:]) == .unverified)
        #expect(check("uuid-p", cli: ["p": "uuid-p"]) == .belongsTo("p"))
        #expect(check("uuid-w", signedIn: false) == .signedOut)
        #expect(Identity.check("w", desktop: [:], cli: cli) == .signedOut)
    }
    @Test func findsADesktopThatIsReallyAnotherAccounts() {
        let out = DesktopIdentity(accountUUID: nil, signedIn: false)
        func claim(_ work: String, _ cli: [String: String], _ mine: DesktopIdentity? = nil) -> (id: String, verified: Bool)? {
            Identity.claimable("p", desktop: ["w": .init(accountUUID: work, signedIn: true), "p": mine ?? out], cli: cli)
        }
        #expect(claim("uuid-p", cli)! == ("w", true))
        #expect(claim("uuid-p", ["w": "uuid-w"])! == ("w", false))
        #expect(claim("uuid-w", cli) == nil); #expect(claim("uuid-w", ["w": "uuid-w"]) == nil)
        #expect(claim("uuid-x", cli) == nil)
        #expect(claim("uuid-p", cli, .init(accountUUID: "uuid-p", signedIn: true)) == nil)
    }
    @Test func findsTwoAccountsOnOneLogin() {
        #expect(Identity.cliTwin("w", cli: cli) == nil)
        #expect(Identity.cliTwin("w", cli: ["w": "same", "p": "same"]) == "p")
    }
    @Test func readsOnlyTheIdAndWhetherSignedIn() throws {
        let s = try Sandbox()
        try s.write("in.json", #"{"lastKnownAccountUuid":"u","oauth:tokenCacheV2":"encrypted"}"#)
        try s.write("out.json", #"{"lastKnownAccountUuid":"u"}"#)
        try s.write("cli.json", #"{"oauthAccount":{"accountUuid":"c"}}"#)
        #expect(Identity.desktop(s.home.appending(path: "in.json")) == .init(accountUUID: "u", signedIn: true))
        #expect(Identity.desktop(s.home.appending(path: "out.json")) == .init(accountUUID: "u", signedIn: false))
        #expect(Identity.desktop(s.home.appending(path: "none.json")).signedIn == false)
        #expect(Identity.cli(s.home.appending(path: "cli.json")) == "c")
    }
    /// Found on a real Mac: with another settings folder, Claude listed its sessions but could open none of them.
    @Test func theStandardDesktopStartsAsFromTheDock() throws {
        let s = try Sandbox(); var st = AppState(firstAccount: s.work); st.add(s.personal)
        #expect(DesktopProfile.environment(s.work, s.paths).isEmpty)
        #expect(DesktopProfile.environment(s.personal, s.paths) == ["CLAUDE_CONFIG_DIR": s.paths.cliDir(s.personal)!.path])
        st.swapDesktopFolders("w", "p")
        #expect(DesktopProfile.arguments(st.account("p")!, s.paths).isEmpty)
        #expect(DesktopProfile.environment(st.account("p")!, s.paths).isEmpty)
        #expect(DesktopProfile.environment(st.account("w")!, s.paths).isEmpty)
    }
    /// The case found on a real Mac: the standard Desktop folder was signed in to the second account.
    @Test func swappingFoldersFixesAMixUp() throws {
        let s = try Sandbox(); var st = AppState(firstAccount: s.work); st.add(s.personal)
        st.swapDesktopFolders("w", "p")
        #expect(st.account("p")!.desktopFolder == nil); #expect(st.account("w")!.desktopFolder == "p")
        #expect(st.account("w")!.cliFolder == nil); #expect(st.account("p")!.cliFolder == "p")
        #expect(DesktopProfile.accountID(arguments: ["Claude"], state: st, paths: s.paths) == "p")
        #expect(DesktopProfile.arguments(st.account("w")!, s.paths) == ["--user-data-dir=\(s.paths.profiles.path)/p/desktop"])
    }
    @Test func readsAccountsSavedByTheFirstVersion() throws {
        let old = #"{"accounts":[{"id":"a","name":"Work","color":"purple","isDefault":true},{"id":"b","name":"Me","color":"teal","isDefault":false,"browser":{"bundleID":"x","browserName":"Dia","directory":"Default","displayName":"D"}}],"cliAccountID":"a","desktopAccountID":"b","desktopMode":"quitAndReopen","shareSkills":true,"refreshMinutes":2,"hotKey":"off"}"#
        let st = try JSONDecoder().decode(AppState.self, from: Data(old.utf8))
        #expect(st.accounts[0].cliFolder == nil); #expect(st.accounts[0].desktopFolder == nil)
        #expect(st.accounts[1].cliFolder == "b"); #expect(st.accounts[1].browser?.engine == .chromium)
        #expect(st.refreshMinutes == 2)
        #expect(try JSONDecoder().decode(AppState.self, from: JSONEncoder().encode(st)) == st)
    }
    @Test func removingOneAccountLeavesAFolderAnotherUses() throws {
        let s = try Sandbox(); var st = AppState(firstAccount: s.work); st.add(s.personal)
        try s.store.createProfile(s.personal, shareSkills: false); st.swapDesktopFolders("w", "p")
        try s.store.trashProfile(st.account("p")!)
        #expect(!s.fm.fileExists(atPath: s.paths.profiles.appending(path: "p/cli").path))
        #expect(s.fm.fileExists(atPath: s.paths.profiles.appending(path: "p/desktop").path))
    }
}

@Suite struct MCPTests {
    @Test func secretsStayOutOfWhatTheAppKeeps() throws {
        let s = try Sandbox()
        try s.write("c.json", #"{"mcpServers":{"a":{"type":"http","url":"https://x.y/mcp","headers":{"Authorization":"Bearer real-secret","X":"${VAR}"}},"b":{"command":"npx","args":["-y","pkg"],"env":{"KEY":"real-secret"}}}}"#)
        let list = MCPServer.read(s.home.appending(path: "c.json"))
        #expect(list.map(\.name) == ["a", "b"])
        #expect(list[0].secretNames == ["Authorization"]); #expect(list[0].references == ["X": "${VAR}"])
        #expect(list[1].transport == .stdio); #expect(list[1].summary == "npx -y pkg")
        #expect(!String(decoding: try JSONEncoder().encode(list), as: UTF8.self).contains("real-secret"))
    }
    @Test func jsonHasOnlyAskedForValues() throws {
        let m = MCPServer(name: "m", transport: .stdio, command: "npx", args: ["a b"], secretNames: ["KEY"])
        let j = try JSONSerialization.jsonObject(with: m.json(values: ["KEY": "v", "OTHER": "no"])) as! [String: Any]
        #expect(j["env"] as? [String: String] == ["KEY": "v"]); #expect(j["args"] as? [String] == ["a b"])
    }
    @Test func checksInput() {
        func p(_ n: String, _ u: String) -> String? { MCPServer(name: n, transport: .http, url: u).problem }
        #expect(p("ok", "https://a.b/mcp") == nil); #expect(p("ok", "http://localhost:3000") == nil)
        #expect(p("ok", "http://a.b") != nil); #expect(p("ok", "a.b") != nil); #expect(p("--bad name", "https://a.b") != nil); #expect(p("", "https://a.b") != nil)
        #expect(MCPServer.catalog.allSatisfy { $0.problem == nil })
    }
    @Test func splitsCommands() {
        #expect(ShellWords.split(#"npx -y "my pkg" 'a "b"' c\ d """#) == ["npx", "-y", "my pkg", #"a "b""#, "c d", ""])
        #expect(ShellWords.split("  ").isEmpty); #expect(ShellWords.split("echo $HOME;ls") == ["echo", "$HOME;ls"])
    }
    @Test func pluginList() throws {
        let j = #"[{"id":"github@m","scope":"user","enabled":true,"mcpServers":{"github":{}}},{"id":"x@m","scope":"project","enabled":true},{"id":"y@m","scope":"user","enabled":false,"mcpServers":{}}]"#
        #expect(try Plugin.parse(Data(j.utf8)) == [Plugin(id: "github@m", enabled: true, hasMCP: true), Plugin(id: "y@m", enabled: false, hasMCP: false)])
        #expect(throws: ToolError.self) { try Plugin.parse(Data("no".utf8)) }
    }
    @Test func errorsAndInputPassThroughCommands() async throws {
        let sh = URL(filePath: "/bin/sh"), tmp = URL(filePath: "/tmp")
        let out = try await Command.run(sh, ["-c", "cat; echo bad >&2; exit 3"], environment: [:], directory: tmp, input: Data("hello".utf8), timeout: 5)
        #expect(out.code == 3); #expect(out.stdout == Data("hello".utf8)); #expect(out.stderr == Data("bad\n".utf8))
        let big = try await Command.run(sh, ["-c", "head -c 300000 /dev/zero >&2; echo ok"], environment: ["PATH": "/usr/bin:/bin"], directory: tmp, timeout: 10)
        #expect(big.stderr.count == 300_000); #expect(big.stdout == Data("ok\n".utf8))
    }
}
