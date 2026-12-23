import AppKit
import Observation
import Security
import SwitcherCore

/// Finds new versions among this app's GitHub releases, checks the download, and swaps the app.
@MainActor @Observable
final class Updater {
    enum Phase: Equatable { case idle, checking, upToDate, available, downloading, installing, failed(String) }
    private(set) var phase = Phase.idle
    private(set) var release: Release?

    static let page = URL(string: "https://github.com/ahmedkamal95/claude-account-switcher/releases")!
    static var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0" }
    @ObservationIgnored var feed = URL(string: "https://api.github.com/repos/ahmedkamal95/claude-account-switcher/releases/latest")!
    @ObservationIgnored private let app = Bundle.main.bundleURL
    /// Extra arguments for the new version, used by the update test.
    @ObservationIgnored private var relaunchArguments: [String] = []

    init() {
        #if DEBUG
        let env = ProcessInfo.processInfo.environment
        if let test = env["CHECK_FEEDS"] { feed = URL(string: test + "none.json")! }
        if let mark = env["CHECK_RELAUNCH"] { relaunchArguments = ["--args", "--relaunched", mark] }
        #endif
    }

    var isBusy: Bool { [.checking, .downloading, .installing].contains(phase) }

    /// Sends a plain request: no account, no identifier, nothing about this Mac.
    @discardableResult
    func check() async -> Bool {
        guard !isBusy else { return false }
        phase = .checking
        do {
            var r = URLRequest(url: feed, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
            r.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            r.setValue("ClaudeSwitcher", forHTTPHeaderField: "User-Agent")
            let (data, response) = try await URLSession(configuration: .ephemeral).data(for: r)
            switch (response as? HTTPURLResponse)?.statusCode {
            case 200: break
            case 404: throw ToolError("No version has been published yet.")
            case 403, 429: throw ToolError("GitHub is limiting requests from this network. Try again in an hour.")
            default: throw ToolError("GitHub didn't answer as expected. Try again later.")
            }
            let found = try Release.parse(data)
            release = found.isNewer(than: Self.version) ? found : nil
            phase = release == nil ? .upToDate : .available
        } catch {
            phase = .failed(error.localizedDescription)
        }
        return release != nil
    }

    func install() async {
        guard !isBusy, let release else { return }
        phase = .downloading
        let fm = FileManager.default
        var temp: URL?
        defer { if let temp { try? fm.removeItem(at: temp) } }
        do {
            guard app.pathExtension == "app", !app.path.contains("/AppTranslocation/"), !app.path.hasPrefix("/Volumes/"),
                  fm.isWritableFile(atPath: app.deletingLastPathComponent().path) else {
                throw ToolError("Move Claude Switcher to the Applications folder first, then update.")
            }
            // A folder on the same disk, so the swap is a quick rename.
            let folder = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true)
            temp = folder
            let zip = folder.appending(path: "update.zip")
            let (file, response) = try await URLSession(configuration: .ephemeral).download(from: release.zip)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw ToolError("The download failed. Try again later.") }
            try fm.moveItem(at: file, to: zip)
            phase = .installing
            let new = try await Self.unpack(zip, release, folder, id: Bundle.main.bundleIdentifier ?? "", team: Self.team(app))
            let old = folder.appending(path: "old.app")
            try fm.moveItem(at: app, to: old)
            do { try fm.moveItem(at: new, to: app) } catch {
                try fm.moveItem(at: old, to: app)
                throw error
            }
            try relaunch()
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    /// Checks the file against GitHub's checksum, then the app inside it, before anything is replaced.
    private nonisolated static func unpack(_ zip: URL, _ release: Release, _ folder: URL, id: String, team: String?) async throws -> URL {
        guard try release.matches(zip) else { throw ToolError("The download doesn't match its checksum, so it wasn't installed.") }
        let unpacked = folder.appending(path: "new"), fm = FileManager.default
        let result = try await Command.run(URL(filePath: "/usr/bin/ditto"), ["-x", "-k", zip.path, unpacked.path],
                                           environment: ["PATH": "/usr/bin:/bin"], directory: folder, timeout: 120)
        let new = try? fm.contentsOfDirectory(at: unpacked, includingPropertiesForKeys: nil).first { $0.pathExtension == "app" }
        guard result.code == 0, let new, let info = NSDictionary(contentsOf: new.appending(path: "Contents/Info.plist")) else { throw ToolError("The download has no app in it.") }
        guard info["CFBundleIdentifier"] as? String == id, info["CFBundleShortVersionString"] as? String == release.version else {
            throw ToolError("The download isn't the version it says it is, so it wasn't installed.")
        }
        if let least = info["LSMinimumSystemVersion"] as? String {
            let v = least.split(separator: ".").compactMap { Int($0) } + [0, 0, 0]
            guard ProcessInfo.processInfo.isOperatingSystemAtLeast(.init(majorVersion: v[0], minorVersion: v[1], patchVersion: v[2])) else {
                throw ToolError("Version \(release.version) needs macOS \(least) or later.")
            }
        }
        var code: SecStaticCode?
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode)
        guard SecStaticCodeCreateWithPath(new as CFURL, [], &code) == errSecSuccess, let code, SecStaticCodeCheckValidity(code, flags, nil) == errSecSuccess,
              team == nil || Self.team(new) == team else {
            throw ToolError("The new version's signature isn't valid, so it wasn't installed.")
        }
        return new
    }

    /// Set when the app is signed with an Apple Developer ID. Updates must then come from the same developer.
    private nonisolated static func team(_ app: URL) -> String? {
        var code: SecStaticCode?, info: CFDictionary?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
              SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess else { return nil }
        return (info as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String
    }

    private func relaunch() throws {
        let p = Process()
        p.executableURL = URL(filePath: "/bin/sh")
        // Waits for this copy to quit. The paths are arguments, so nothing in them can run as script.
        p.arguments = ["-c", "pid=$1; shift; while /bin/kill -0 \"$pid\" 2>/dev/null; do /bin/sleep 0.2; done; exec /usr/bin/open \"$@\"",
                       "sh", "\(getpid())", app.path] + relaunchArguments
        try p.run()
        NSApp.terminate(nil)
    }
}
