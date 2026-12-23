import AppKit
import Observation
import SwitcherCore

@MainActor @Observable
final class AppModel {
    var state: AppState { didSet { if state != oldValue { save(oldValue) } } }
    var usage: [String: Usage] = [:]
    var usageErrors: [String: String] = [:]
    var cliStatus: [String: CLIStatus] = [:]
    /// Accounts whose Desktop app is open right now, read from the running processes.
    var openDesktops: Set<String> = []
    /// Who each side is really signed in as, by account id.
    var cliUUIDs: [String: String] = [:]
    var desktopIdentities: [String: DesktopIdentity] = [:]
    var mcpServers: [String: [MCPServer]] = [:]
    var plugins: [String: [Plugin]] = [:]
    /// MCP or plugin switches that are being applied: "account/name".
    var busy: Set<String> = []
    var githubUsers: [String] = []
    var browserProfiles: [BrowserProfile] = []
    var now = Date()
    var message: String?
    var problem: String?
    var pendingDesktop: Account?
    var isSwitchingDesktop = false
    var isRefreshing = false
    var shellIsOn = false
    /// Set once this app's data is gone, so nothing writes it again.
    private(set) var isUninstalled = false
    @ObservationIgnored private var isUninstalling = false
    /// Where uninstalling moved things.
    private(set) var trashed: [URL] = []

    let paths: Paths
    let store: Store
    let cli: ClaudeCLI
    let isDemo: Bool
    @ObservationIgnored private let desktop: DesktopController
    @ObservationIgnored private var loops: [Task<Void, Never>] = []
    let updater = Updater()
    /// Shortcuts another app already has.
    var refusedShortcuts: Set<ShortcutAction> = []
    var notifications = Notifier.Permission.unknown
    /// Until the person answers, macOS already reports the permission as denied.
    var isAskingForNotifications: Bool { openQuestions > 0 }
    private var openQuestions = 0
    var claudeVersion: String?
    @ObservationIgnored var onShortcutsChange: ([String: Shortcut]) -> Set<ShortcutAction> = { _ in [] }
    @ObservationIgnored var onThemeChange: (Theme) -> Void = { _ in }
    /// Whether the app can restart itself without interrupting anyone.
    @ObservationIgnored var isIdle: () -> Bool = { true }

    init(paths: Paths, state: AppState, isDemo: Bool = false) {
        self.paths = paths
        self.state = state
        self.isDemo = isDemo
        store = Store(paths: paths)
        cli = ClaudeCLI(paths: paths)
        desktop = DesktopController(paths: paths)
        usage = store.loadUsage()
        shellIsOn = ShellSetup.isOn(paths)
    }

    // MARK: Saving

    private func save(_ old: AppState) {
        if state.theme != old.theme { onThemeChange(state.theme) }
        if state.shortcuts != old.shortcuts { refusedShortcuts = onShortcutsChange(state.shortcuts) }
        guard !isDemo, !isUninstalled else { return }
        attempt { try store.save(state) }
        let active = state.account(state.cliAccountID)
        if active != old.account(old.cliAccountID) { attempt { try store.activateCLI(active) } }
        if state.shareSkills != old.shareSkills {
            for account in state.accounts { attempt { try store.setSharing(account, on: state.shareSkills) } }
        }
    }

    private func attempt(_ work: () throws -> Void) {
        do { try work() } catch { problem = error.localizedDescription }
    }

    // MARK: Start and refresh

    func start() {
        guard !isDemo else { return }
        attempt {
            try store.save(state)
            try Launcher.install(paths: paths, store: store)
            try store.activateCLI(state.account(state.cliAccountID))
        }
        reloadChoices()
        startLoops()
    }

    private func startLoops() {
        loops.append(Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                let minutes = self?.state.refreshMinutes ?? 5
                try? await Task.sleep(for: .seconds(Double(minutes) * 60))
            }
        })
        loops.append(Task { [weak self] in
            while !Task.isCancelled {
                self?.tick()
                try? await Task.sleep(for: .seconds(15))
            }
        })
        loops.append(Task { [weak self] in
            while !Task.isCancelled {
                await self?.lookForUpdate()
                try? await Task.sleep(for: .seconds(1800))
            }
        })
    }

    func tick() {
        guard !isDemo, !isUninstalled else { return }
        now = Date()
        openDesktops = desktop.openAccounts(state)
        shellIsOn = ShellSetup.isOn(paths)
        // Claude can also be opened from the Dock, so follow what is really open.
        if !isSwitchingDesktop, openDesktops.count == 1, let id = openDesktops.first, state.desktopAccountID != id {
            state.desktopAccountID = id
        }
        readIdentities()
        for (id, u) in usage {
            let fresh = u.droppingExpired(now: now)
            if fresh != u { usage[id] = fresh }
        }
    }

    func readIdentities() {
        guard !isDemo else { return }
        var cli: [String: String] = [:], desktops: [String: DesktopIdentity] = [:], mcp: [String: [MCPServer]] = [:]
        for a in state.accounts {
            let file = paths.cliConfigFile(a)
            if cliStatus[a.id]?.loggedIn != false { cli[a.id] = Identity.cli(file) }
            desktops[a.id] = Identity.desktop(paths.desktopConfigFile(a))
            mcp[a.id] = MCPServer.read(file)
        }
        if cli != cliUUIDs { cliUUIDs = cli }
        if desktops != desktopIdentities { desktopIdentities = desktops }
        if mcp != mcpServers { mcpServers = mcp }
    }

    func reloadChoices() {
        guard !isDemo else { return }
        browserProfiles = Browsers.choices(installed: InstalledBrowsers.list(), home: paths.home)
        Task { githubUsers = await GitHubCLI.users(home: paths.home) }
        Task { claudeVersion = await cli.version() }
        // macOS shows its question the first time the app opens, and answers by itself after that.
        Task { await askForNotifications() }
    }

    /// Runs every 30 minutes. Asks GitHub when the app has just opened, and then once a day. Installs by itself only when that was chosen, and while no window of the app is open.
    func lookForUpdate() async {
        guard state.updates != .manual else { return }
        if updater.phase == .idle || (state.lastUpdateCheck.map { Date().timeIntervalSince($0) > 86400 } ?? true) { await checkForUpdate() }
        guard updater.release != nil, !Task.isCancelled else { return }
        if state.updates == .automatic {
            if isIdle(), !isSwitchingDesktop, !isRefreshing, busy.isEmpty { await updater.install() }
        } else { await announceUpdate() }
    }

    /// Once per version. It only counts when macOS lets the notification through, so turning notifications on later still brings it.
    private func announceUpdate() async {
        guard state.updates == .notify, let version = updater.release?.version, state.announcedVersion != version,
              await Notifier.shared.permission() == .allowed, state.announcedVersion != version else { return }
        state.announcedVersion = version
        Notifier.shared.send("Claude Switcher \(version) is available", "Open the menu to update.", state.alerts) { error in
            if error != nil { Task { @MainActor in self.state.announcedVersion = nil } }
        }
    }

    func checkForUpdate() async {
        guard !isDemo else { return }
        await updater.check()
        // Only an answer counts for the day. After a failure, the next look in 30 minutes tries again.
        if [.available, .upToDate].contains(updater.phase) { state.lastUpdateCheck = Date() }
    }

    func askForNotifications() async {
        guard !isDemo else { return }
        openQuestions += 1
        let answer = await Notifier.shared.ask()
        openQuestions -= 1
        notifications = answer
        if answer == .allowed { await announceUpdate() }
    }

    func sendTestNotification() async {
        await askForNotifications()
        guard notifications == .allowed else { return }
        let name = state.accounts.first?.name ?? "Work"
        Notifier.shared.send("\(name) has used \(state.alerts.first)% of its 5-hour limit", "This is a test from Claude Switcher.", state.alerts) { error in
            if let text = error?.localizedDescription { Task { @MainActor in self.problem = text } }
        }
    }

    /// nil goes back to the macOS sound.
    func useSound(_ source: URL?) async {
        guard !isDemo else { return }
        problem = nil
        do {
            var file: String?
            if let source { file = try await AlertSound.add(source, to: paths) }
            state.alerts.soundFile = file
            AlertSound.clean(paths, except: file)
            if let file { AlertSound.play(file, paths) }
        } catch { problem = error.localizedDescription }
    }

    func refresh() async {
        guard !isDemo, !isUninstalling, !isUninstalled, !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        await withTaskGroup(of: Void.self) { group in
            for account in state.accounts { group.addTask { await self.refresh(account) } }
        }
        guard !isUninstalled else { return }
        tick()
        store.saveUsage(usage)
    }

    func refresh(_ account: Account) async {
        do {
            let status = try await cli.status(account)
            cliStatus[account.id] = status
            guard status.loggedIn else {
                usage[account.id] = nil
                usageErrors[account.id] = nil
                return
            }
            if let i = state.accounts.firstIndex(where: { $0.id == account.id }), state.accounts[i].email != status.email {
                state.accounts[i].email = status.email
            }
            let new = try await cli.usage(account)
            for event in UsageEvent.between(usage[account.id], new, settings: state.alerts) {
                if !state.alerts.muted.contains(account.id) { Notifier.shared.post(event, account: account, state.alerts) }
            }
            usage[account.id] = new
            usageErrors[account.id] = nil
        } catch {
            usageErrors[account.id] = error.localizedDescription
        }
    }

    var lastUpdated: Date? { usage.values.map(\.fetchedAt).max() }

    // MARK: Switching

    func isActive(_ account: Account, _ surface: Surface) -> Bool { state.activeID(surface) == account.id }

    func choose(_ account: Account, _ surface: Surface) {
        problem = nil
        message = nil
        switch surface {
        case .cli:
            guard !isActive(account, .cli) else { return }
            state.cliAccountID = account.id
            message = shellIsOn || isDemo ? "New terminal sessions use \(account.name)"
                                          : "Turn on terminal switching in Settings to use \(account.name)"
        case .desktop:
            let alreadyOpen = openDesktops.contains(account.id)
            if alreadyOpen && (isActive(account, .desktop) || state.desktopMode == .sideBySide) {
                state.desktopAccountID = account.id
                desktop.bringForward(account, state)
            } else if state.desktopMode == .quitAndReopen && state.asksBeforeClosingDesktop && !openDesktops.isEmpty {
                pendingDesktop = account
            } else {
                Task { await openDesktop(account) }
            }
        }
    }

    func confirmDesktop() {
        guard let account = pendingDesktop else { return }
        pendingDesktop = nil
        Task { await openDesktop(account) }
    }

    func openDesktop(_ account: Account) async {
        guard !isDemo else {
            state.desktopAccountID = account.id
            openDesktops = [account.id]
            message = "Desktop is now on \(account.name)"
            return
        }
        guard !isSwitchingDesktop else { return }
        isSwitchingDesktop = true
        defer { isSwitchingDesktop = false }
        do {
            if state.desktopMode == .quitAndReopen { try await desktop.quitAll(state) }
            try await desktop.open(account)
            for _ in 0..<50 where !desktop.openAccounts(state).contains(account.id) { try await Task.sleep(for: .milliseconds(100)) }
            state.desktopAccountID = account.id
            message = "Desktop is now on \(account.name)"
        } catch {
            problem = error.localizedDescription
        }
        openDesktops = desktop.openAccounts(state)
    }

    // MARK: Who is signed in where

    func desktopSignIn(_ account: Account) -> DesktopSignIn {
        Identity.check(account.id, desktop: desktopIdentities, cli: cliUUIDs)
    }

    /// Another account in the list whose CLI uses the same Claude account.
    func twin(_ account: Account) -> Account? {
        Identity.cliTwin(account.id, cli: cliUUIDs).flatMap(state.account)
    }

    /// Hands this account's Desktop folder to the account it is really signed in as.
    func giveDesktop(of account: Account, to owner: Account) {
        state.swapDesktopFolders(account.id, owner.id)
        tick()
        message = "\(owner.name) now uses that Desktop. Sign in to Desktop for \(account.name)."
    }

    /// Another account's Desktop that is really this account's, or may be.
    func claimableDesktop(_ account: Account) -> (owner: Account, verified: Bool)? {
        guard let c = Identity.claimable(account.id, desktop: desktopIdentities, cli: cliUUIDs), let a = state.account(c.id) else { return nil }
        return (a, c.verified)
    }

    /// After a sign-in: if a Claude on this Mac is already signed in as this account, use that one instead of an empty one.
    func useMatchingDesktop(for account: Account) {
        if let c = claimableDesktop(account), c.verified { giveDesktop(of: c.owner, to: account) }
    }

    /// What pressing Switch will do, in words.
    func switchDetail(_ account: Account) -> String {
        let others = state.accounts.filter { $0.id != account.id && openDesktops.contains($0.id) }.map(\.name).joined(separator: " and ")
        let open = others.isEmpty ? "The open Claude" : "Claude for \(others)"
        return desktopSignIn(account) == .signedOut
            ? "\(open) closes and stays signed in for next time. A separate Claude opens for \(account.name), and asks you to sign in once. Code sessions stay in the Claude they were started in, and running ones will stop."
            : "\(open) closes, and Claude opens for \(account.name). Both stay signed in. Code sessions stay in the Claude they were started in, and running ones will stop."
    }

    // MARK: Accounts

    /// Whether Claude's standard folders, the ones this Mac uses without the app, are free to add.
    var standardIsFree: Bool { !state.accounts.contains { $0.cliFolder == nil } && !state.accounts.contains { $0.desktopFolder == nil } }

    func addAccount(name: String, color: AccountColor, github: String?, browser: BrowserProfile?, useStandard: Bool = false) -> Account? {
        var account = useStandard ? Account.standard(name: name, color: color, githubUser: github)
                                  : Account(name: name, color: color, githubUser: github)
        account.browser = browser
        if !isDemo {
            do { try store.createProfile(account, shareSkills: state.shareSkills) } catch {
                problem = error.localizedDescription
                return nil
            }
        }
        state.add(account)
        Task { await refresh(account); tick() }
        return account
    }

    /// Any account can go. Its own folders are signed out and moved to the Trash.
    /// Claude's standard folders stay, and are only signed out if asked.
    func remove(_ account: Account, signOutStandard: Bool = false) async {
        problem = nil
        guard !isDemo else { state.remove(account.id); return }
        if account.desktopFolder != nil, desktop.openAccounts(state).contains(account.id) {
            problem = "Quit Claude Desktop for \(account.name) first, then remove it."
            return
        }
        do {
            if account.cliFolder != nil || signOutStandard, try await cli.status(account).loggedIn { try await cli.logout(account) }
            try store.trashProfile(account)
            usage[account.id] = nil
            usageErrors[account.id] = nil
            cliStatus[account.id] = nil
            state.remove(account.id)
            store.saveUsage(usage)
            tick()
        } catch {
            problem = error.localizedDescription
        }
    }

    /// Adds the Claude this Mac already uses, with a name guessed from its plan.
    func addThisMac() async {
        guard standardIsFree else { return }
        let status = isDemo ? nil : try? await cli.status(Account.standard(name: "Personal", color: .teal))
        let isWork = ["team", "enterprise"].contains(status?.plan ?? "")
        guard standardIsFree else { return }
        _ = addAccount(name: isWork ? "Work" : "Personal", color: isWork ? .purple : .teal, github: nil, browser: nil, useStandard: true)
    }

    // MARK: Uninstall

    enum UninstallResult: Equatable {
        case blocked(String), signOutFailed(String), done(appIsInTrash: Bool)
    }

    /// Signs out and removes what this app made, then the app itself. Claude's standard folders are left alone.
    /// `evenIfSignedIn` goes on when Claude Code can't sign an account out.
    func uninstall(app: URL, evenIfSignedIn: Bool = false) async -> UninstallResult {
        guard !isDemo else { return .done(appIsInTrash: true) }
        let open = desktop.openAccounts(state)
        if let a = state.accounts.first(where: { $0.desktopFolder != nil && open.contains($0.id) }) {
            return .blocked("Quit Claude Desktop for \(a.name) first, then try again.")
        }
        // A refresh still running would create the folder again.
        isUninstalling = true
        loops.forEach { $0.cancel() }
        loops = []
        defer {
            isUninstalling = false
            if !isUninstalled { startLoops() }
        }
        while isRefreshing { try? await Task.sleep(for: .milliseconds(100)) }
        if !evenIfSignedIn {
            for a in state.accounts where a.cliFolder != nil {
                do { if try await cli.status(a).loggedIn { try await cli.logout(a) } } catch {
                    return .signOutFailed("Couldn't sign \(a.name) out of the CLI: \(error.localizedDescription)")
                }
            }
        }
        do {
            // First, so a terminal never points at a launcher that is gone.
            try ShellSetup.turnOff(paths)
            isUninstalled = true
            if let url = try store.trashEverything() { trashed.append(url) }
        } catch {
            isUninstalled = false
            return .blocked(error.localizedDescription)
        }
        shellIsOn = false
        try? LoginItem.set(false)
        AlertSound.clean(paths, except: nil)
        if let id = Bundle.main.bundleIdentifier { UserDefaults.standard.removePersistentDomain(forName: id) }
        // Fails when the app runs from the DMG or a read-only place. The person then does this step.
        var inTrash: NSURL?
        let gone = app.pathExtension == "app" && (try? FileManager.default.trashItem(at: app, resultingItemURL: &inTrash)) != nil
        if let url = inTrash as URL? { trashed.append(url) }
        return .done(appIsInTrash: gone)
    }

    // MARK: MCP servers and plugins

    /// Everything that can be switched on: saved ones, plus any found in an account.
    var allMCPServers: [MCPServer] {
        var seen = Set<String>()
        return (state.mcpLibrary + state.accounts.flatMap { mcpServers[$0.id] ?? [] }).filter { seen.insert($0.name).inserted }
            .sorted { $0.name < $1.name }
    }
    var allPlugins: [Plugin] {
        var seen = Set<String>()
        return state.accounts.flatMap { plugins[$0.id] ?? [] }
            .filter { $0.marketplace != "builtin" && seen.insert($0.id).inserted }.sorted { ($0.hasMCP ? 0 : 1, $0.id) < ($1.hasMCP ? 0 : 1, $1.id) }
    }

    func hasMCP(_ server: MCPServer, _ account: Account) -> Bool { mcpServers[account.id]?.contains { $0.name == server.name } ?? false }
    func hasPlugin(_ plugin: Plugin, _ account: Account) -> Bool { plugins[account.id]?.first { $0.id == plugin.id }?.enabled ?? false }

    func loadPlugins() async {
        guard !isDemo else { return }
        await withTaskGroup(of: Void.self) { group in
            for a in state.accounts {
                group.addTask {
                    if let list = try? await self.cli.plugins(a) { await MainActor.run { self.plugins[a.id] = list } }
                }
            }
        }
    }

    func setMCP(_ server: MCPServer, on: Bool, for account: Account, values: [String: String] = [:]) async {
        if !state.mcpLibrary.contains(where: { $0.name == server.name }) { state.mcpLibrary.append(server) }
        guard !isDemo else {
            mcpServers[account.id, default: []].removeAll { $0.name == server.name }
            if on { mcpServers[account.id, default: []].append(server) }
            return
        }
        await apply("\(account.id)/\(server.name)") {
            on ? try await self.cli.addMCP(server, values: values, to: account) : try await self.cli.removeMCP(server.name, from: account)
        }
        readIdentities()
    }

    func forgetMCP(_ server: MCPServer) async {
        for a in state.accounts where hasMCP(server, a) { await setMCP(server, on: false, for: a) }
        if !state.accounts.contains(where: { hasMCP(server, $0) }) { state.mcpLibrary.removeAll { $0.name == server.name } }
    }

    func setPlugin(_ plugin: Plugin, on: Bool, for account: Account) async {
        guard !isDemo else {
            plugins[account.id, default: []].removeAll { $0.id == plugin.id }
            plugins[account.id, default: []].append(Plugin(id: plugin.id, enabled: on, hasMCP: plugin.hasMCP))
            return
        }
        let others = state.accounts.filter { $0.id != account.id }
        await apply("\(account.id)/\(plugin.id)") { try await self.cli.setPlugin(plugin.id, on: on, for: account, others: others) }
        if let list = try? await cli.plugins(account) { plugins[account.id] = list }
    }

    private func apply(_ key: String, _ work: () async throws -> Void) async {
        guard busy.insert(key).inserted else { return }
        defer { busy.remove(key) }
        problem = nil
        do { try await work() } catch { problem = error.localizedDescription }
    }

    func move(_ account: Account, by offset: Int) {
        guard let i = state.accounts.firstIndex(of: account), state.accounts.indices.contains(i + offset) else { return }
        state.accounts.swapAt(i, i + offset)
    }

    func setShell(_ on: Bool) {
        guard !isDemo else { shellIsOn = on; return }
        attempt { on ? try ShellSetup.turnOn(paths) : try ShellSetup.turnOff(paths) }
        shellIsOn = ShellSetup.isOn(paths)
    }

    /// Opens a sign-in link in the account's browser. Returns a note when it couldn't choose the profile.
    func open(_ link: URL, for account: Account) async -> String? {
        guard let browser = account.browser else {
            return NSWorkspace.shared.open(link) ? nil : "Your browser didn't open. Copy the link instead."
        }
        let isRunning = !NSRunningApplication.runningApplications(withBundleIdentifier: browser.bundleID).isEmpty
        let o = Browsers.opening(link, in: browser, isRunning: isRunning)
        let home = paths.home, env = ["HOME": home.path, "PATH": "/usr/bin:/bin"]
        let run = { (tool: String, args: [String]) async -> Bool in
            let out = try? await Command.run(URL(filePath: tool), args, environment: env, directory: home, timeout: 70)
            return out?.code == 0
        }
        if await run(o.tool, o.arguments), o.choosesProfile { return nil }
        if let plain = o.fallback, !(await run("/usr/bin/open", plain)) { return "\(browser.browserName) didn't open. Copy the link instead." }
        return "Opened in \(browser.browserName), but not in a chosen profile. If it shows the wrong one, copy the link into \(browser.displayName ?? "the right profile")."
    }
}
