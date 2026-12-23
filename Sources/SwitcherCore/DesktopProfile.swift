import Foundation

public enum DesktopProfile {
    static let flag = "--user-data-dir="

    public static func arguments(_ account: Account, _ paths: Paths) -> [String] {
        paths.desktopDir(account).map { [flag + $0.path] } ?? []
    }

    /// Claude's standard Desktop folder always starts as it does from the Dock. Its Code sessions are kept in the standard
    /// settings folder, and pointing it anywhere else makes them all seem lost.
    /// A folder this app made gets its account's own settings, plugins and MCP servers.
    public static func environment(_ account: Account, _ paths: Paths) -> [String: String] {
        guard account.desktopFolder != nil, let dir = paths.cliDir(account) else { return [:] }
        return ["CLAUDE_CONFIG_DIR": dir.path]
    }

    /// Which account a running Claude belongs to, from the arguments it was started with. nil: not one of ours.
    public static func accountID(arguments: [String], state: AppState, paths: Paths) -> String? {
        guard let dir = arguments.first(where: { $0.hasPrefix(flag) })?.dropFirst(flag.count) else {
            return state.accounts.first { $0.desktopFolder == nil }?.id
        }
        return state.accounts.first { paths.desktopDir($0)?.path == String(dir) }?.id
    }

    /// The arguments of a process, from the kernel. Works for the user's own processes.
    public static func arguments(of pid: pid_t) -> [String]? {
        var mib = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4 else { return nil }
        var buf = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buf, &size, nil, 0) == 0 else { return nil }
        return parse(Array(buf.prefix(size)))
    }

    /// Layout: argc, executable path, zero padding, then argc strings, each ended by a zero.
    static func parse(_ buf: [UInt8]) -> [String]? {
        guard buf.count > 4 else { return nil }
        let argc = Int(buf.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) })
        var i = 4
        while i < buf.count, buf[i] != 0 { i += 1 }
        while i < buf.count, buf[i] == 0 { i += 1 }
        var args: [String] = []
        while args.count < argc, i < buf.count {
            let start = i
            while i < buf.count, buf[i] != 0 { i += 1 }
            args.append(String(decoding: buf[start..<i], as: UTF8.self))
            i += 1
        }
        return args
    }
}
