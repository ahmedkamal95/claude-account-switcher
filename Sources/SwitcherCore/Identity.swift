import Foundation

/// Who a folder is signed in as. Only an account id and a yes or no: never a token.
public struct DesktopIdentity: Equatable, Sendable {
    public var accountUUID: String?
    public var signedIn: Bool
    public init(accountUUID: String?, signedIn: Bool) { self.accountUUID = accountUUID; self.signedIn = signedIn }
}

public enum DesktopSignIn: Equatable, Sendable {
    case signedOut
    case matches
    /// Signed in as another account in the list. Holds that account's id.
    case belongsTo(String)
    /// Signed in, but not as the account the CLI uses, and not as any other in the list.
    case someoneElse
    /// Signed in, with nothing to compare it to yet.
    case unverified
}

public enum Identity {
    public static func desktop(_ configFile: URL) -> DesktopIdentity {
        guard let data = try? Data(contentsOf: configFile),
              let j = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return DesktopIdentity(accountUUID: nil, signedIn: false)
        }
        // Claude drops this entry when it signs out. Its value is encrypted and is not used.
        let signedIn = j["oauth:tokenCacheV2"] != nil || j["oauth:tokenCache"] != nil
        return DesktopIdentity(accountUUID: j["lastKnownAccountUuid"] as? String, signedIn: signedIn)
    }

    public static func cli(_ configFile: URL) -> String? {
        guard let data = try? Data(contentsOf: configFile),
              let j = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let account = j["oauthAccount"] as? [String: Any] else { return nil }
        return account["accountUuid"] as? String
    }

    public static func check(_ id: String, desktop: [String: DesktopIdentity], cli: [String: String]) -> DesktopSignIn {
        guard let d = desktop[id], d.signedIn else { return .signedOut }
        guard let uuid = d.accountUUID else { return .unverified }
        if cli[id] == uuid { return .matches }
        if let owner = cli.filter({ $0.value == uuid }).keys.sorted().first { return .belongsTo(owner) }
        return cli[id] == nil ? .unverified : .someoneElse
    }

    /// For an account whose own Desktop is signed out: another account's Desktop that is really this one's.
    /// `verified` means the account ids match. Otherwise it is only known not to belong where it is listed.
    public static func claimable(_ id: String, desktop: [String: DesktopIdentity], cli: [String: String]) -> (id: String, verified: Bool)? {
        guard check(id, desktop: desktop, cli: cli) == .signedOut else { return nil }
        let others = desktop.keys.filter { $0 != id }.sorted()
        if cli[id] != nil {
            return others.first { check($0, desktop: desktop, cli: cli) == .belongsTo(id) }.map { ($0, true) }
        }
        return others.first { check($0, desktop: desktop, cli: cli) == .someoneElse }.map { ($0, false) }
    }

    /// Another account whose CLI is signed in to the same Claude account.
    public static func cliTwin(_ id: String, cli: [String: String]) -> String? {
        guard let mine = cli[id] else { return nil }
        return cli.filter { $0.key != id && $0.value == mine }.keys.sorted().first
    }
}
