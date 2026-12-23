#if DEBUG
import AppKit
import SwitcherCore

/// `ClaudeSwitcher --check` drives the running app with a throwaway accounts folder and the real Claude apps.
/// It never completes a sign-in, edits ~/.zshrc, or quits a Claude it did not open.
@MainActor
enum SelfCheck {
    static let root = FileManager.default.temporaryDirectory.appending(path: "switcher-check-\(getpid())")

    static func model() -> AppModel {
        var state = AppState(firstAccount: Account.standard(name: "Work", color: .purple))
        state.desktopMode = .sideBySide
        return AppModel(paths: Paths(root: root), state: state)
    }

    static func wait(_ seconds: Double, until done: () -> Bool) async -> Bool {
        let end = Date() + seconds
        while !done() { if Date() > end { return false }; try? await Task.sleep(for: .milliseconds(100)) }
        return true
    }

    /// Saves a real window, title bar included, when CHECK_SHOTS names a folder.
    static func capture(_ window: NSWindow?, _ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["CHECK_SHOTS"], let view = window?.contentView?.superview,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(filePath: dir).appending(path: "live-\(name).png"))
    }

    /// `--status`: who each real account is signed in as. Reads only, and prints no emails.
    static func printStatus() {
        guard let state = try? Store(paths: Paths()).load() else { return print("no accounts yet") }
        let m = AppModel(paths: Paths(), state: state)
        m.readIdentities()
        for a in state.accounts { print(a.name, "| Desktop:", m.desktopSignIn(a), "| same CLI login as:", m.twin(a)?.name ?? "nobody") }
    }

    /// `--check-uninstall <empty folder>`: uninstalls a copy of the app, using that folder as the home folder and a stand-in for `claude`.
    /// Run it from a bundle with its own identifier, since it moves that bundle to the Trash.
    static func uninstall(_ delegate: AppDelegate, home: URL) async {
        var failures = 0
        func check(_ name: String, _ ok: Bool) { print(ok ? "ok   " : "FAIL ", name); if !ok { failures += 1 } }
        let fm = FileManager.default, paths = Paths(home: home), app = Bundle.main.bundleURL
        guard home.path != NSHomeDirectory(), (try? fm.contentsOfDirectory(atPath: home.path))?.isEmpty == true,
              Bundle.main.bundleIdentifier?.hasSuffix(".check") == true else { print("FAIL  needs an empty folder and a test bundle"); exit(1) }
        func write(_ path: String, _ text: String) {
            let u = home.appending(path: path)
            try? fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? Data(text.utf8).write(to: u)
        }
        func read(_ path: String) -> String { (try? String(contentsOf: home.appending(path: path), encoding: .utf8)) ?? "" }
        // Signed in until it is asked to log out. Notes each logout with its folder.
        write(".local/bin/claude", """
        #!/bin/sh
        case "$1 $2" in
          "auth status") if [ -e "$CLAUDE_CONFIG_DIR/out" ]; then echo '{"loggedIn":false}'; else echo '{"loggedIn":true,"email":"a@example.com","subscriptionType":"team"}'; fi;;
          "auth logout") if [ -e "$HOME/refuse" ]; then echo "no network" >&2; exit 1; fi; echo "${CLAUDE_CONFIG_DIR:-standard}" >> "$HOME/logouts"; touch "$CLAUDE_CONFIG_DIR/out";;
          *) sleep 1; echo '{}';;
        esac
        """)
        try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: home.appending(path: ".local/bin/claude").path)
        write(".zshrc", "export KEEP=1\n")
        write(".claude/settings.json", "{}")
        write(".claude.json", "{}")
        write("Library/Application Support/Claude/config.json", "{}")

        check("a new install has no accounts", (try? Store(paths: paths).load()) == .some(nil) && AppState().accounts.isEmpty)
        let m = AppModel(paths: paths, state: AppState())
        m.start()
        await m.addThisMac()
        check("the Claude on this Mac is added when asked", m.state.accounts.map(\.name) == ["Work"] && m.state.accounts[0].cliFolder == nil && !m.standardIsFree)
        guard let own = m.addAccount(name: "Personal", color: .teal, github: nil, browser: nil) else { print("FAIL  add account"); exit(1) }
        let folder = paths.cliDir(own)!.path
        m.setShell(true)
        check("terminal switching is on", read(".zshrc").contains("claude-switcher"))

        // The case from a real Mac: the Claude that was already here is signed in to Desktop as the second account.
        write(".claude.json", #"{"oauthAccount":{"accountUuid":"W"}}"#)
        write("Library/Application Support/Claude/config.json", #"{"lastKnownAccountUuid":"P","oauth:tokenCacheV2":"x"}"#)
        m.tick()
        check("before Personal signs in, the app asks whose Desktop it is", m.claimableDesktop(own).map { $0.owner.name == "Work" && !$0.verified } ?? false)
        try? Data(#"{"oauthAccount":{"accountUuid":"P"}}"#.utf8).write(to: paths.cliConfigFile(own))
        m.tick()
        m.useMatchingDesktop(for: own)
        check("after it signs in, Personal uses the Claude that is already open", m.state.account(own.id).map { $0.desktopFolder == nil && m.desktopSignIn($0) == .matches } ?? false)
        check("Work gets the empty one", m.desktopSignIn(m.state.accounts[0]) == .signedOut)

        write("refuse", "")
        let refused = await m.uninstall(app: app)
        check("a failed sign-out stops before anything is removed", { if case .signOutFailed = refused { true } else { false } }()
              && fm.fileExists(atPath: folder) && fm.fileExists(atPath: app.path) && read(".zshrc").contains("claude-switcher"))
        try? fm.removeItem(at: home.appending(path: "refuse"))

        check("refresh goes on after a failed uninstall", await wait(10) { m.isRefreshing })
        // Start a refresh too, since one that finishes late must not bring the folder back.
        Task { await m.refresh() }
        // From here on, press the real buttons.
        delegate.model = m
        delegate.showSettings(.general)
        delegate.route.sheet = .uninstall
        check("the Uninstall dialog opens", await wait(5) { delegate.settings?.attachedSheet != nil })
        try? await Task.sleep(for: .seconds(1))
        pressMainButton(delegate.settings?.attachedSheet)
        check("pressing Uninstall moves the app to the Trash", await wait(15) { m.isUninstalled && !fm.fileExists(atPath: app.path) })
        check("only the added account is signed out", read("logouts") == folder + "\n")
        check("~/.zshrc is back as it was", read(".zshrc") == "export KEEP=1\n")
        m.state.refreshMinutes = 30
        m.tick()
        await m.refresh()
        try? await Task.sleep(for: .seconds(3))
        check("the app's folder is gone and stays gone", !fm.fileExists(atPath: paths.root.path))
        check("Claude's own folders are untouched", read(".claude/settings.json") == "{}" && read(".claude.json").contains("W")
              && read("Library/Application Support/Claude/config.json").contains("tokenCacheV2"))
        check("installing again starts empty", (try? Store(paths: paths).load()) == .some(nil))
        for url in m.trashed { try? fm.removeItem(at: url) }
        check("test items are out of the Trash", m.trashed.count == 2 && !m.trashed.contains { fm.fileExists(atPath: $0.path) })
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: nil) { [failures] _ in
            print("ok    pressing Quit quits the app")
            print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
            exit(failures == 0 ? 0 : 1)
        }
        pressMainButton(delegate.settings?.attachedSheet)
        try? await Task.sleep(for: .seconds(5))
        print("FAIL  pressing Quit quits the app\n\(failures + 1) FAILED")
        exit(1)
    }

    /// `--check-links`: presses Sign in and Open for every profile of the browser CHECK_BROWSER, with CHECK_LINK as the link.
    static func links(_ delegate: AppDelegate) async {
        let m = model()
        m.reloadChoices()
        delegate.model = m
        for profile in m.browserProfiles where profile.bundleID == ProcessInfo.processInfo.environment["CHECK_BROWSER"] {
            guard var a = m.addAccount(name: "Test \(profile.label)", color: .teal, github: nil, browser: profile) else { continue }
            a.browser = profile
            delegate.showSettings(.accounts)
            delegate.route.sheet = .signIn(a)
            _ = await wait(5) { delegate.settings?.attachedSheet != nil }
            try? await Task.sleep(for: .seconds(1))
            for _ in 0..<2 {
                if let sheet = delegate.settings?.attachedSheet { press(sheet, NSPoint(x: sheet.frame.width - 68, y: sheet.frame.height - 127)) }
                try? await Task.sleep(for: .milliseconds(700))
            }
            try? await Task.sleep(for: .seconds(4))
            capture(delegate.settings?.attachedSheet, "sign-in-\(profile.directory ?? "")")
            delegate.route.sheet = nil
            try? await Task.sleep(for: .seconds(1))
            print("pressed Open for \(profile.label)")
        }
        try? FileManager.default.removeItem(at: root)
        exit(0)
    }

    /// Clicks the last button of a dialog, which is always in its bottom right corner.
    static func pressMainButton(_ sheet: NSWindow?) {
        if let sheet { press(sheet, NSPoint(x: sheet.frame.width - 50, y: 39)) }
    }

    static func press(_ sheet: NSWindow, _ point: NSPoint) {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let e = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: sheet.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return }
            NSApp.postEvent(e, atStart: false)
        }
    }

    static func run(_ app: AppDelegate) async {
        var failures = 0
        func check(_ name: String, _ ok: Bool) { print(ok ? "ok   " : "FAIL ", name); if !ok { failures += 1 } }
        let m = app.model!
        let work = m.state.accounts[0]

        check("real usage loads", await wait(25) { m.usage[work.id]?.fiveHour != nil })
        let width = app.item.length
        check("toolbar item is on screen", app.item.button?.window?.screen != nil && width > 60)
        m.state.toolbar = ToolbarConfig.Preset.minimal.config
        check("toolbar shrinks with the preset", await wait(3) { app.item.length < width - 20 })

        app.togglePopover()
        check("popover opens", await wait(3) { app.popover.isShown && app.popover.contentSize.height > 200 })
        let height = app.popover.contentSize.height

        guard let new = m.addAccount(name: "Test", color: .teal, github: nil, browser: nil) else { return check("account is added", false) }
        check("popover grows for the new account", await wait(3) { app.popover.contentSize.height > height + 50 })
        await m.refresh(new)
        check("new account is signed out", m.cliStatus[new.id]?.loggedIn == false)
        check("work is still signed in", m.cliStatus[work.id]?.loggedIn == true)

        m.choose(new, .cli)
        let active = try? String(contentsOf: m.paths.activeConfigDir, encoding: .utf8)
        check("CLI switch reaches the launcher", active == m.paths.cliDir(new)?.path)
        check("Desktop choice did not move", m.state.desktopAccountID == work.id)

        let signIn = SignIn()
        signIn.start(new, model: m)
        check("sign-in link reaches the app", await wait(15) { if case .waiting(let u) = signIn.phase { u.host() == "claude.com" } else { false } })
        signIn.cancel()

        for page in SettingsPage.sidebar {
            app.showSettings(page)
            try? await Task.sleep(for: .milliseconds(150))
            check("settings page opens: \(page.rawValue)", app.settings?.isVisible == true && app.route.page == page)
            if page == .toolbar || page == .accounts { capture(app.settings, page.rawValue) }
        }
        check("no field is selected in Settings", !(app.settings?.firstResponder is NSText))
        app.settings?.close()
        check("browsers are found", !m.browserProfiles.isEmpty)

        // MCP servers, through the real commands
        let linear = MCPServer.catalog.first { $0.name == "linear" }!
        await m.setMCP(linear, on: true, for: new)
        check("MCP server turns on for one account only", m.hasMCP(linear, new) && !m.hasMCP(linear, work))
        let mcpSignIn = SignIn()
        mcpSignIn.start(new, .mcp("linear"), model: m)
        check("MCP sign-in link reaches the app", await wait(25) { if case .waiting(let u) = mcpSignIn.phase { u.host() == "mcp.linear.app" } else { false } })
        mcpSignIn.cancel()
        let keyed = MCPServer(name: "keyed", transport: .stdio, command: "true", secretNames: ["API_KEY"])
        await m.setMCP(keyed, on: true, for: new, values: ["API_KEY": "check-secret-123"])
        let read = { (u: URL) in (try? String(contentsOf: u, encoding: .utf8)) ?? "" }
        check("a secret goes to Claude Code", read(m.paths.cliConfigFile(new)).contains("check-secret-123"))
        check("the app keeps no copy of it", !read(m.paths.stateFile).contains("check-secret-123") && read(m.paths.stateFile).contains("API_KEY"))
        await m.forgetMCP(linear)
        await m.forgetMCP(keyed)
        check("MCP servers are removed", m.mcpServers[new.id]?.isEmpty == true && m.state.mcpLibrary.isEmpty && m.problem == nil)
        let plugin = Plugin(id: "github@claude-plugins-official", enabled: false, hasMCP: true)
        await m.setPlugin(plugin, on: true, for: new)
        check("plugin turns on" + (m.problem.map { ": \($0)" } ?? ""), m.hasPlugin(plugin, new))
        await m.setPlugin(plugin, on: false, for: new)
        check("plugin turns off", !m.hasPlugin(plugin, new))

        // Only the test account is in this state, so other Claude windows are never matched.
        var only = m.state
        only.accounts = [new]
        let desktop = DesktopController(paths: m.paths)
        let before = NSRunningApplication.runningApplications(withBundleIdentifier: DesktopController.bundleID).map(\.processIdentifier)
        m.choose(new, .desktop)
        check("Desktop opens beside the other one", await wait(20) { desktop.openAccounts(only) == [new.id] })
        check("CLI choice did not move", m.state.cliAccountID == new.id)
        try? await Task.sleep(for: .seconds(8))
        do { try await desktop.quitAll(only); check("Desktop quits when asked", desktop.openAccounts(only).isEmpty) }
        catch { check("Desktop quits when asked: \(error.localizedDescription)", false) }
        let after = Set(NSRunningApplication.runningApplications(withBundleIdentifier: DesktopController.bundleID).map(\.processIdentifier))
        check("other Claude windows kept running", !before.isEmpty && after.isSuperset(of: before))

        await m.remove(new)
        check("account is removed", m.state.accounts.count == 1 && m.state.cliAccountID == work.id
              && !FileManager.default.fileExists(atPath: m.paths.cliDir(new)!.path))
        // Removing the account this Mac already used must not sign anything out.
        await m.remove(work)
        check("the last account can be removed", m.state.accounts.isEmpty && m.problem == nil)
        check("the launcher goes back to Claude's own folder", read(m.paths.activeConfigDir).isEmpty)
        app.togglePopover()
        try? await Task.sleep(for: .milliseconds(400))
        check("popover works with no accounts", app.item.length > 20)
        let again = m.addAccount(name: "Back", color: .blue, github: nil, browser: nil, useStandard: m.standardIsFree)
        check("it can be added back, still signed in", await wait(20) { again.map { m.cliStatus[$0.id]?.loggedIn == true } ?? false })
        try? FileManager.default.removeItem(at: root)
        print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
        exit(failures == 0 ? 0 : 1)
    }
}
#endif
