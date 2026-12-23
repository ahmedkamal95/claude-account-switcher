import Foundation

public enum Launcher {
    /// Runs the real, unmodified `claude` with the active account's folder.
    /// The GitHub token is read from `gh` at start and passed on in memory; it is never written down.
    public static let script = #"""
    #!/bin/sh
    # Installed by Claude Switcher. Starts the real claude with the active account.
    root="${CLAUDE_SWITCHER_HOME:-$HOME/.claude-switcher}"
    self="$root/bin/claude"

    real=""
    old_ifs=$IFS; IFS=:
    for dir in $PATH "$HOME/.local/bin" /opt/homebrew/bin /usr/local/bin; do
      [ -n "$dir" ] || continue
      if [ -x "$dir/claude" ] && [ ! -d "$dir/claude" ] && ! [ "$dir/claude" -ef "$self" ]; then
        real="$dir/claude"; break
      fi
    done
    IFS=$old_ifs
    if [ -z "$real" ]; then
      echo "Claude Switcher: could not find Claude Code. Install it, then try again." >&2
      exit 127
    fi

    # A folder chosen by hand, or by the Claude session this runs in, wins.
    if [ -z "${CLAUDE_CONFIG_DIR:-}" ]; then
      config=""; gh_user=""
      [ -r "$root/active/config-dir" ] && config=$(cat "$root/active/config-dir")
      [ -r "$root/active/github-user" ] && gh_user=$(cat "$root/active/github-user")
      if [ -n "$config" ]; then
        if [ ! -d "$config" ]; then
          echo "Claude Switcher: this account's folder is missing: $config" >&2
          exit 1
        fi
        CLAUDE_CONFIG_DIR=$config; export CLAUDE_CONFIG_DIR
      fi
      if [ -n "$gh_user" ]; then
        # Never fall back to another account's token.
        unset GH_TOKEN GITHUB_TOKEN GITHUB_PERSONAL_ACCESS_TOKEN
        token=$(gh auth token --hostname github.com --user "$gh_user" 2>/dev/null) || token=""
        if [ -n "$token" ]; then
          GH_TOKEN=$token; GITHUB_PERSONAL_ACCESS_TOKEN=$token
          export GH_TOKEN GITHUB_PERSONAL_ACCESS_TOKEN
        else
          echo "Claude Switcher: GitHub account $gh_user is not signed in to gh, so GitHub is off for this session." >&2
        fi
        unset token
      fi
    fi
    exec "$real" "$@"
    """# + "\n"

    /// `claude auth login` calls $BROWSER with its link. This hands the link to the app instead of opening it.
    public static let linkCatcher = #"""
    #!/bin/sh
    umask 077
    [ -n "$CLAUDE_SWITCHER_LINK_FILE" ] && printf '%s' "$1" > "$CLAUDE_SWITCHER_LINK_FILE.tmp" \
      && mv "$CLAUDE_SWITCHER_LINK_FILE.tmp" "$CLAUDE_SWITCHER_LINK_FILE"
    """# + "\n"

    public static func install(paths: Paths, store: Store) throws {
        for (url, text) in [(paths.launcher, script), (paths.linkCatcher, linkCatcher)] {
            try store.makePrivateDir(url.deletingLastPathComponent())
            try Data(text.utf8).write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        }
        try store.makePrivateDir(paths.workDir)
    }
}

/// Adds or removes one marked block in ~/.zshrc.
public enum ShellSetup {
    static let start = "# >>> claude-switcher >>>"
    static let end = "# <<< claude-switcher <<<"
    static let block = "\(start)\nexport PATH=\"$HOME/.claude-switcher/bin:$PATH\"\n\(end)\n"

    public static func isOn(_ paths: Paths) -> Bool {
        (try? String(contentsOf: paths.zshrc, encoding: .utf8))?.contains(start) ?? false
    }

    public static func turnOn(_ paths: Paths) throws {
        let old = try read(paths)
        guard !old.contains(start) else { return }
        // At the end, so it comes before folders that earlier lines put on PATH.
        let gap = old.isEmpty ? "" : old.hasSuffix("\n") ? "\n" : "\n\n"
        try write(old + gap + block, paths)
    }

    public static func turnOff(_ paths: Paths) throws {
        let old = try read(paths)
        guard let a = old.range(of: start), let b = old.range(of: end, range: a.upperBound..<old.endIndex) else { return }
        var head = String(old[..<a.lowerBound]), tail = String(old[b.upperBound...])
        if tail.hasPrefix("\n") { tail.removeFirst() }
        if head.hasSuffix("\n\n") { head.removeLast() }
        try write(head + tail, paths)
    }

    /// Missing is fine; unreadable is not, or the file would be replaced by the block alone.
    private static func read(_ paths: Paths) throws -> String {
        guard FileManager.default.fileExists(atPath: paths.zshrc.path) else { return "" }
        return try String(contentsOf: paths.zshrc, encoding: .utf8)
    }

    private static func write(_ text: String, _ paths: Paths) throws {
        let fm = FileManager.default
        // Follow a dotfiles symlink instead of replacing it.
        let file = paths.zshrc.resolvingSymlinksInPath()
        let mode = (try? fm.attributesOfItem(atPath: file.path))?[.posixPermissions]
        if fm.fileExists(atPath: file.path) {
            let backup = paths.root.appending(path: "zshrc-backup")
            try fm.createDirectory(at: paths.root, withIntermediateDirectories: true)
            try Data(contentsOf: file).write(to: backup, options: .atomic)
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: backup.path)
        }
        try Data(text.utf8).write(to: file, options: .atomic)
        if let mode { try fm.setAttributes([.posixPermissions: mode], ofItemAtPath: file.path) }
    }
}
