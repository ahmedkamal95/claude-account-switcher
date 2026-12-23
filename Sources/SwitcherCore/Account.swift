import Foundation

public enum AccountColor: String, Codable, CaseIterable, Sendable {
    case purple, teal, coral, blue, pink, amber
}

public struct BrowserProfile: Codable, Hashable, Sendable {
    public enum Engine: String, Codable, Sendable { case chromium, firefox, plain }
    public var bundleID: String
    public var browserName: String
    /// Chromium: the profile's folder name. Firefox: the profile's name. nil: just open the browser.
    public var directory: String?
    public var displayName: String?
    public var engine: Engine

    public init(bundleID: String, browserName: String, directory: String? = nil, displayName: String? = nil, engine: Engine = .plain) {
        self.bundleID = bundleID
        self.browserName = browserName
        self.directory = directory
        self.displayName = displayName
        self.engine = engine
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        bundleID = try c.decode(String.self, forKey: .bundleID)
        browserName = try c.decode(String.self, forKey: .browserName)
        directory = try c.decodeIfPresent(String.self, forKey: .directory)
        displayName = try c.decodeIfPresent(String.self, forKey: .displayName)
        engine = try c.decodeIfPresent(Engine.self, forKey: .engine) ?? (directory == nil ? .plain : .chromium)
    }

    public var label: String { displayName.map { "\(browserName) – \($0)" } ?? browserName }
}

public struct Account: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var color: AccountColor
    /// Which profile folder each side uses. nil is Claude's standard folder, the one it uses without this app.
    /// The two are separate because the CLI and Desktop can start out signed in to different accounts.
    public var cliFolder: String?
    public var desktopFolder: String?
    public var email: String?
    public var githubUser: String?
    public var browser: BrowserProfile?

    /// An account with folders of its own.
    public init(id: String = UUID().uuidString.lowercased(), name: String, color: AccountColor,
                email: String? = nil, githubUser: String? = nil, browser: BrowserProfile? = nil) {
        self.id = id
        self.name = name
        self.color = color
        cliFolder = id
        desktopFolder = id
        self.email = email
        self.githubUser = githubUser
        self.browser = browser
    }

    /// The account that Claude on this Mac already uses.
    public static func standard(id: String = UUID().uuidString.lowercased(), name: String, color: AccountColor,
                                email: String? = nil, githubUser: String? = nil) -> Account {
        var a = Account(id: id, name: name, color: color, email: email, githubUser: githubUser)
        a.cliFolder = nil
        a.desktopFolder = nil
        return a
    }

    private enum OldKeys: String, CodingKey { case isDefault }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        color = try c.decode(AccountColor.self, forKey: .color)
        email = try c.decodeIfPresent(String.self, forKey: .email)
        githubUser = try c.decodeIfPresent(String.self, forKey: .githubUser)
        browser = try c.decodeIfPresent(BrowserProfile.self, forKey: .browser)
        if let isDefault = try decoder.container(keyedBy: OldKeys.self).decodeIfPresent(Bool.self, forKey: .isDefault) {
            // Saved by 0.1.0, where one flag covered both sides.
            cliFolder = isDefault ? nil : id
            desktopFolder = isDefault ? nil : id
        } else {
            cliFolder = try c.decodeIfPresent(String.self, forKey: .cliFolder)
            desktopFolder = try c.decodeIfPresent(String.self, forKey: .desktopFolder)
        }
    }

    public var initial: String { name.trimmingCharacters(in: .whitespaces).first.map { String($0).uppercased() } ?? "?" }
}

public enum Surface: String, Codable, CaseIterable, Sendable {
    case desktop, cli
    public var title: String { self == .desktop ? "Desktop" : "CLI" }
}

public enum DesktopSwitchMode: String, Codable, CaseIterable, Sendable {
    case quitAndReopen, sideBySide
}

public struct AppState: Codable, Equatable, Sendable {
    public var accounts: [Account]
    public var cliAccountID: String
    public var desktopAccountID: String
    public var toolbar = ToolbarConfig()
    public var alerts = AlertSettings()
    public var desktopMode = DesktopSwitchMode.quitAndReopen
    public var shareSkills = true
    public var refreshMinutes = 5
    public var shortcuts: [String: Shortcut] = [:]
    public var theme = Theme.system
    public var updates = UpdateMode.notify
    public var lastUpdateCheck: Date?
    /// The version the person was last told about, so each is announced once.
    public var announcedVersion: String?
    public var asksBeforeClosingDesktop = true
    /// MCP servers offered to every account, including ones that are off everywhere.
    public var mcpLibrary: [MCPServer] = []

    /// A new install: no accounts until the person adds one.
    public init() {
        accounts = []
        cliAccountID = ""
        desktopAccountID = ""
    }

    public init(firstAccount: Account) {
        accounts = [firstAccount]
        cliAccountID = firstAccount.id
        desktopAccountID = firstAccount.id
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        accounts = try c.decode([Account].self, forKey: .accounts)
        cliAccountID = try c.decode(String.self, forKey: .cliAccountID)
        desktopAccountID = try c.decode(String.self, forKey: .desktopAccountID)
        toolbar = try c.decodeIfPresent(ToolbarConfig.self, forKey: .toolbar) ?? .init()
        alerts = try c.decodeIfPresent(AlertSettings.self, forKey: .alerts) ?? .init()
        desktopMode = try c.decodeIfPresent(DesktopSwitchMode.self, forKey: .desktopMode) ?? .quitAndReopen
        shareSkills = try c.decodeIfPresent(Bool.self, forKey: .shareSkills) ?? true
        refreshMinutes = try c.decodeIfPresent(Int.self, forKey: .refreshMinutes) ?? 5
        let old = try decoder.container(keyedBy: OldKeys.self)
        shortcuts = try c.decodeIfPresent([String: Shortcut].self, forKey: .shortcuts)
            ?? (try old.decodeIfPresent(OldHotKey.self, forKey: .hotKey)?.shortcut).map { [ShortcutAction.openMenu.rawValue: $0] } ?? [:]
        theme = try c.decodeIfPresent(Theme.self, forKey: .theme) ?? .system
        updates = try c.decodeIfPresent(UpdateMode.self, forKey: .updates) ?? .notify
        lastUpdateCheck = try c.decodeIfPresent(Date.self, forKey: .lastUpdateCheck)
        announcedVersion = try c.decodeIfPresent(String.self, forKey: .announcedVersion)
        asksBeforeClosingDesktop = try c.decodeIfPresent(Bool.self, forKey: .asksBeforeClosingDesktop) ?? true
        mcpLibrary = try c.decodeIfPresent([MCPServer].self, forKey: .mcpLibrary) ?? []
    }

    private enum OldKeys: String, CodingKey { case hotKey }

    public subscript(_ action: ShortcutAction) -> Shortcut? {
        get { shortcuts[action.rawValue] }
        set { shortcuts[action.rawValue] = newValue }
    }

    /// The account after the active one, for switching with a shortcut.
    public func next(_ surface: Surface) -> Account? {
        guard accounts.count > 1 else { return nil }
        let i = accounts.firstIndex { $0.id == activeID(surface) } ?? -1
        return accounts[(i + 1) % accounts.count]
    }

    public func account(_ id: String) -> Account? { accounts.first { $0.id == id } }

    public func activeID(_ surface: Surface) -> String { surface == .cli ? cliAccountID : desktopAccountID }

    /// Drops an account. Anything that used it moves to the first one left, or to none.
    public mutating func remove(_ id: String) {
        accounts.removeAll { $0.id == id }
        alerts.muted.remove(id)
        let next = accounts.first?.id ?? ""
        if cliAccountID == id { cliAccountID = next }
        if desktopAccountID == id { desktopAccountID = next }
    }

    public mutating func add(_ account: Account) {
        accounts.append(account)
        if self.account(cliAccountID) == nil { cliAccountID = account.id }
        if self.account(desktopAccountID) == nil { desktopAccountID = account.id }
    }

    /// Swaps which Desktop folder two accounts use. Nothing on disk moves.
    public mutating func swapDesktopFolders(_ a: String, _ b: String) {
        guard let i = accounts.firstIndex(where: { $0.id == a }), let j = accounts.firstIndex(where: { $0.id == b }) else { return }
        (accounts[i].desktopFolder, accounts[j].desktopFolder) = (accounts[j].desktopFolder, accounts[i].desktopFolder)
    }
}
