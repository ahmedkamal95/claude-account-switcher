import Foundation

public enum Browsers {
    /// Browsers whose profiles can be listed and opened by name. Any other browser still works, without a profile.
    static let known: [(id: String, name: String, data: String, engine: BrowserProfile.Engine)] = [
        ("com.google.Chrome", "Chrome", "Google/Chrome", .chromium),
        ("com.google.Chrome.beta", "Chrome Beta", "Google/Chrome Beta", .chromium),
        ("com.microsoft.edgemac", "Edge", "Microsoft Edge", .chromium),
        ("com.brave.Browser", "Brave", "BraveSoftware/Brave-Browser", .chromium),
        ("com.vivaldi.Vivaldi", "Vivaldi", "Vivaldi", .chromium),
        ("org.chromium.Chromium", "Chromium", "Chromium", .chromium),
        ("company.thebrowser.dia", "Dia", "Dia/User Data", .chromium),
        ("org.mozilla.firefox", "Firefox", "Firefox", .firefox),
        ("org.mozilla.firefoxdeveloperedition", "Firefox Developer Edition", "Firefox", .firefox),
    ]

    /// Every installed browser, with one entry per profile where profiles are known.
    public static func choices(installed: [(id: String, name: String)],
                               home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [BrowserProfile] {
        installed.flatMap { app -> [BrowserProfile] in
            let plain = BrowserProfile(bundleID: app.id, browserName: app.name)
            guard let k = known.first(where: { $0.id == app.id }) else { return [plain] }
            let dir = home.appending(path: "Library/Application Support/\(k.data)")
            let found: [BrowserProfile]
            if k.engine == .firefox {
                found = (try? String(contentsOf: dir.appending(path: "profiles.ini"), encoding: .utf8))
                    .map { parseFirefox($0, bundleID: k.id, name: k.name) } ?? []
            } else {
                found = (try? Data(contentsOf: dir.appending(path: "Local State"))).map { parse($0, bundleID: k.id, name: k.name) } ?? []
            }
            return found.isEmpty ? [plain] : found
        }.sorted { $0.label.localizedStandardCompare($1.label) == .orderedAscending }
    }

    static func parse(_ data: Data, bundleID: String, name: String) -> [BrowserProfile] {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let profile = root["profile"] as? [String: Any],
              let cache = profile["info_cache"] as? [String: [String: Any]] else { return [] }
        return cache.map { dir, info in
            BrowserProfile(bundleID: bundleID, browserName: name, directory: dir,
                           displayName: info["name"] as? String ?? dir, engine: .chromium)
        }.sorted { ($0.directory ?? "") < ($1.directory ?? "") }
    }

    static func parseFirefox(_ ini: String, bundleID: String, name: String) -> [BrowserProfile] {
        var inProfile = false
        return ini.split(whereSeparator: \.isNewline).compactMap { line in
            if line.hasPrefix("[") { inProfile = line.hasPrefix("[Profile"); return nil }
            guard inProfile, line.hasPrefix("Name=") else { return nil }
            let n = String(line.dropFirst(5))
            return BrowserProfile(bundleID: bundleID, browserName: name, directory: n, displayName: n, engine: .firefox)
        }
    }

    /// Runs `tool`. When that fails, or can't choose the profile, `fallback` opens the link in whatever profile the browser shows.
    public struct Opening: Equatable, Sendable {
        public var tool: String
        public var arguments: [String]
        public var choosesProfile: Bool
        public var fallback: [String]?
    }

    public static func opening(_ url: URL, in p: BrowserProfile, isRunning: Bool) -> Opening {
        let link = url.absoluteString
        let plain = ["-b", p.bundleID, link]
        switch (p.engine, p.directory) {
        case (.chromium, _?) where p.bundleID == dia:
            // Dia refuses to start twice, so a profile can only be chosen by asking the open one.
            return Opening(tool: "/usr/bin/osascript", arguments: ["-e", diaScript, link, p.displayName ?? ""], choosesProfile: true, fallback: plain)
        case (.chromium, let dir?):
            // These hand the link to the copy that is already open.
            return Opening(tool: "/usr/bin/open", arguments: ["-n", "-b", p.bundleID, "--args", "--profile-directory=\(dir)", link],
                           choosesProfile: true, fallback: plain)
        case (.firefox, let name?) where !isRunning:
            return Opening(tool: "/usr/bin/open", arguments: ["-n", "-b", p.bundleID, "--args", "-P", name, link], choosesProfile: true, fallback: plain)
        default:
            return Opening(tool: "/usr/bin/open", arguments: plain, choosesProfile: p.directory == nil, fallback: nil)
        }
    }

    static let dia = "company.thebrowser.dia"

    /// The link and the profile's name come in as arguments, so nothing in them can run as script.
    static let diaScript = """
    on run argv
      with timeout of 60 seconds
        tell application id "company.thebrowser.dia"
          activate
          repeat 20 times
            if (count of windows) > 0 then exit repeat
            delay 0.1
          end repeat
          if (count of windows) is 0 then
            make new window
            delay 0.5
          end if
          set w to window 1
          set p to first profile of w whose name is (item 2 of argv)
          make new tab at end of tabs of p with properties {URL:(item 1 of argv)}
          focus p
        end tell
      end timeout
    end run
    """
}
