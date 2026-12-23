#if DEBUG
import AppKit
import Carbon.HIToolbox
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
        write("Library/Sounds/Claude Switcher - Glass.caf", "x")
        write("Library/Sounds/Other.aiff", "x")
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
        check("its notification sound is gone, and other sounds stay", read("Library/Sounds/Claude Switcher - Glass.caf").isEmpty && read("Library/Sounds/Other.aiff") == "x")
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

    /// Clicks a point counted from the top left of a window, like the points in its picture.
    static func click(_ window: NSWindow, _ x: Double, _ y: Double) {
        press(window, NSPoint(x: x, y: window.frame.height - y))
    }

    static func type(_ window: NSWindow, _ key: String, code: Int, _ flags: NSEvent.ModifierFlags) {
        if let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                    context: nil, characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: UInt16(code)) { NSApp.postEvent(e, atStart: false) }
    }

    /// What macOS sends when a global shortcut is pressed.
    static func fire(_ action: ShortcutAction) {
        var event: EventRef?
        CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed), 0, 0, &event)
        var id = EventHotKeyID(signature: 0x43535754, id: UInt32(ShortcutAction.allCases.firstIndex(of: action)!))
        SetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), MemoryLayout<EventHotKeyID>.size, &id)
        SendEventToEventTarget(event, GetApplicationEventTarget())
    }

    /// `--check-settings <empty home>`: presses the controls in Settings, then updates this copy from the feeds at CHECK_FEEDS.
    /// scripts/check-settings.sh prepares the copy and the feeds.
    static func settings(_ app: AppDelegate) async {
        var failures = 0
        func check(_ name: String, _ ok: Bool) { print(ok ? "ok   " : "FAIL ", name); if !ok { failures += 1 } }
        setvbuf(stdout, nil, _IOLBF, 0)
        let env = ProcessInfo.processInfo.environment, m = app.model!
        guard let feeds = env["CHECK_FEEDS"], Bundle.main.bundleIdentifier?.hasSuffix(".settingscheck") == true else { print("FAIL  use scripts/check-settings.sh"); exit(1) }
        m.state.updates = .manual
        if env["CHECK_AUTOMATIC"] != nil {
            _ = await wait(10) { !m.updater.isBusy }
            m.state.lastUpdateCheck = nil
            m.state.updates = .notify
            m.updater.feed = URL(string: feeds + "none.json")!
            await m.lookForUpdate()
            check("a failed check doesn't count for the day", m.updater.phase == .failed("No version has been published yet.") && m.state.lastUpdateCheck == nil)
            m.updater.feed = URL(string: feeds + "same.json")!
            await m.lookForUpdate()
            check("so the next look tries again", m.updater.phase == .upToDate && m.state.lastUpdateCheck != nil)
            m.updater.feed = URL(string: feeds + "good.json")!
            await m.lookForUpdate()
            check("after an answer it waits a day", m.updater.release == nil)

            // Notifications are off when the update is found, and turned on later.
            let mac = Notifier.shared
            mac.testAnswer = .denied
            m.state.lastUpdateCheck = nil
            await m.lookForUpdate()
            check("with notifications off, an update isn't counted as announced", m.updater.release != nil && mac.testSent.isEmpty && m.state.announcedVersion == nil)
            mac.testAnswer = .allowed
            await m.askForNotifications()
            check("turning them on announces it", mac.testSent == ["Claude Switcher 9.9.9 is available"] && m.state.announcedVersion == "9.9.9")
            await m.lookForUpdate()
            await m.askForNotifications()
            check("and only once", mac.testSent.count == 1)
            let reopened = AppModel(paths: m.paths, state: m.state)
            reopened.updater.feed = m.updater.feed
            await reopened.lookForUpdate()
            check("after reopening the app, the Update button is back without a second notification", reopened.updater.release != nil && mac.testSent.count == 1)
            m.state.updates = .automatic
            app.showSettings(.general)
            await m.lookForUpdate()
            check("an automatic update waits while Settings is open", m.updater.release != nil && m.updater.phase == .available)
            app.settings?.close()
            Task { await m.lookForUpdate() }
            print(failures == 0 ? "PASSED SO FAR" : "\(failures) FAILED")
            try? await Task.sleep(for: .seconds(60))
            print("FAIL  the update installs by itself: \(m.updater.phase)")
            exit(1)
        }
        app.showSettings(.general)
        _ = await wait(5) { app.settings?.isVisible == true }
        app.settings?.setContentSize(NSSize(width: 900, height: 1000))
        try? await Task.sleep(for: .seconds(1))
        let w = app.settings!
        let isDark = { w.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }

        click(w, 825, 134)
        check("Dark turns the window dark", await wait(3) { m.state.theme == .dark && isDark() })
        try? await Task.sleep(for: .milliseconds(400))
        capture(w, "general-dark")
        click(w, 773, 134)
        check("Light turns it light", await wait(3) { m.state.theme == .light && !isDark() })
        click(w, 692, 134)
        check("Follow system lets macOS decide", await wait(3) { m.state.theme == .system && NSApp.appearance == nil })

        check("another copy holds the macOS login item", LoginItem.state == .off)
        click(w, 833, 182)
        check("Open at login turns on anyway, without an error", await wait(5) { LoginItem.state == .on } && m.problem == nil)
        try? await Task.sleep(for: .milliseconds(400))
        capture(w, "general-light")
        click(w, 833, 182)
        check("and off again, leaving no file", await wait(5) { LoginItem.state == .off } && !FileManager.default.fileExists(atPath: LoginItem.agentFile!.path))

        app.route.page = .shortcuts
        try? await Task.sleep(for: .milliseconds(600))
        click(w, 767, 134)
        try? await Task.sleep(for: .milliseconds(400))
        type(w, "j", code: kVK_ANSI_J, [])
        try? await Task.sleep(for: .milliseconds(300))
        check("a plain letter is refused", m.state[.openMenu] == nil)
        capture(w, "shortcuts-hint")
        type(w, "j", code: kVK_ANSI_J, [.control, .option, .shift])
        check("pressing keys sets the shortcut", await wait(3) { m.state[.openMenu]?.label == "⌃⌥⇧J" } && m.refusedShortcuts.isEmpty)
        fire(.openMenu)
        check("the shortcut opens the menu", await wait(3) { app.popover.isShown })
        app.popover.close()
        try? await Task.sleep(for: .milliseconds(500))
        click(w, 767, 284)
        try? await Task.sleep(for: .milliseconds(400))
        type(w, "j", code: kVK_ANSI_J, [.control, .option, .shift])
        check("the same keys move to the new action", await wait(3) { m.state[.refresh] != nil && m.state[.openMenu] == nil })
        click(w, 838, 284)
        check("a shortcut can be cleared", await wait(3) { m.state.shortcuts.isEmpty })

        app.route.page = .alerts
        try? await Task.sleep(for: .milliseconds(600))
        click(w, 833, 185)
        check("the alert sound can be turned off", await wait(3) { !m.state.alerts.sound })
        check("settings are saved", await wait(3) { (try? Store(paths: m.paths).load())??.alerts.sound == false })

        let sounds = AlertSound.folder(m.paths), given = URL(filePath: env["CHECK_SOUNDS"] ?? "/")
        try? FileManager.default.createDirectory(at: sounds, withIntermediateDirectories: true)
        try? Data("x".utf8).write(to: sounds.appending(path: "Someone else's.aiff"))
        let list = { Set((try? FileManager.default.contentsOfDirectory(atPath: sounds.path)) ?? []) }
        await m.useSound(AlertSound.included.appending(path: "Glass.aiff"))
        check("a macOS sound can be chosen", m.state.alerts.soundFile == "Claude Switcher - Glass.caf" && NSSound(contentsOf: sounds.appending(path: "Claude Switcher - Glass.caf"), byReference: true) != nil)
        await m.useSound(given.appending(path: "My sound.m4a"))
        check("your own file can be chosen", m.state.alerts.soundFile == "Claude Switcher - My sound.caf" && m.problem == nil)
        check("only the chosen copy is kept, and other sounds stay", list() == ["Claude Switcher - My sound.caf", "Someone else's.aiff"])
        await m.useSound(given.appending(path: "long.wav"))
        check("a sound over 30 seconds is refused", m.problem?.contains("30 seconds") == true && m.state.alerts.soundFile == "Claude Switcher - My sound.caf")
        await m.useSound(given.appending(path: "text.mp3"))
        check("a file that isn't a sound is refused", m.problem?.contains("can't play") == true)
        m.state.alerts.sound = true
        try? await Task.sleep(for: .milliseconds(500))
        capture(w, "alerts-sound")
        await m.useSound(nil)
        check("the Mac default can be chosen again", m.state.alerts.soundFile == nil && m.problem == nil && list() == ["Someone else's.aiff"])

        app.route.page = .general
        try? await Task.sleep(for: .milliseconds(600))
        func look(_ feed: String) async {
            m.updater.feed = URL(string: feeds + feed + ".json")!
            click(w, 807, 326)
            _ = await wait(10) { m.updater.phase != .idle && !m.updater.isBusy }
            try? await Task.sleep(for: .milliseconds(400))
        }
        let before = try? Data(contentsOf: Bundle.main.executableURL!)
        await look("none")
        check("with nothing published it says so", m.updater.phase == .failed("No version has been published yet."))
        await look("same")
        check("the same version is not an update", m.updater.phase == .upToDate)
        for (feed, words) in [("checksum", "checksum"), ("tampered", "signature"), ("other", "isn't the version")] {
            m.updater.feed = URL(string: feeds + feed + ".json")!
            await m.updater.check()
            try? await Task.sleep(for: .milliseconds(500))
            click(w, 815, 326)
            let refused = await wait(30) { if case .failed(let t) = m.updater.phase { t.contains(words) } else { false } }
            check("a bad download is refused: \(feed)", refused)
            check("and the app is unchanged", (try? Data(contentsOf: Bundle.main.executableURL!)) == before && Updater.version == "0.0.1")
        }
        m.updater.feed = URL(string: feeds + "good.json")!
        await m.updater.check()
        try? await Task.sleep(for: .milliseconds(500))
        capture(w, "update")
        print(failures == 0 ? "PASSED SO FAR" : "\(failures) FAILED")
        click(w, 815, 326)
        try? await Task.sleep(for: .seconds(45))
        print("FAIL  pressing Update restarts the app: \(m.updater.phase)")
        exit(1)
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
