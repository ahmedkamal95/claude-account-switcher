import AppKit
import SwiftUI
import SwitcherCore

/// Sample accounts in a throwaway folder: nothing real is read or changed.
@MainActor
enum Demo {
    static func model() -> AppModel {
        let work = Account.standard(id: "work", name: "Work", color: .purple, email: "work@example.com", githubUser: "work-github")
        let home = Account(id: "personal", name: "Personal", color: .teal, email: "me@example.com", githubUser: "my-github",
                           browser: BrowserProfile(bundleID: "com.google.Chrome", browserName: "Chrome", directory: "Default", displayName: "Personal", engine: .chromium))
        var state = AppState(firstAccount: work)
        state.accounts.append(home)
        state.desktopAccountID = home.id
        let dir = FileManager.default.temporaryDirectory.appending(path: "claude-switcher-demo")
        let m = AppModel(paths: Paths(home: dir), state: state, isDemo: true)
        let now = m.now
        m.usage = [
            "work": Usage(fiveHour: .init(percent: 34, resetsAt: now + 4.8 * 3600), sevenDay: .init(percent: 61, resetsAt: now + 4.6 * 86400), fetchedAt: now - 70),
            "personal": Usage(fiveHour: .init(percent: 88, resetsAt: now + 1.7 * 3600), sevenDay: .init(percent: 22, resetsAt: now + 1.7 * 86400), fetchedAt: now - 70),
        ]
        let on = { CLIStatus(loggedIn: true, email: $0, plan: "max") }
        m.cliStatus = ["work": on("work@example.com"), "personal": on("me@example.com")]
        m.openDesktops = ["personal"]
        m.githubUsers = ["my-github", "work-github"]
        m.browserProfiles = [home.browser!]
        m.shellIsOn = true
        m.notifications = .allowed
        m.claudeVersion = "2.1.5"
        m.state[.openMenu] = Shortcut(keyCode: 8, modifiers: Shortcut.control | Shortcut.option, key: "C")
        m.state[.nextCLI] = Shortcut(keyCode: 45, modifiers: Shortcut.control | Shortcut.option, key: "N")
        m.cliUUIDs = ["work": "a", "personal": "b"]
        m.desktopIdentities = ["work": .init(accountUUID: "a", signedIn: true), "personal": .init(accountUUID: "b", signedIn: true)]
        let c = Dictionary(uniqueKeysWithValues: MCPServer.catalog.map { ($0.name, $0) })
        m.mcpServers = ["work": [c["github"]!, c["atlassian"]!, c["figma"]!], "personal": [c["github"]!, c["linear"]!]]
        m.plugins = ["work": [Plugin(id: "slack@official", enabled: true, hasMCP: true), Plugin(id: "code-review@official", enabled: true, hasMCP: false)],
                     "personal": [Plugin(id: "code-review@official", enabled: true, hasMCP: false)]]
        return m
    }
}

/// Draws every screen with sample data into PNG files, for checking the design and for the README.
@MainActor
enum Snapshots {
    static func write(to dir: URL) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for dark in [false, true] {
            let suffix = dark ? "dark" : "light"
            let m = Demo.model()
            save(PopoverView(model: m), "popover-\(suffix)", dir, dark)
            let bars = VStack(alignment: .trailing, spacing: 14) {
                ForEach(ToolbarConfig.Preset.allCases, id: \.self) { p in
                    ToolbarLabel(state: { var s = m.state; s.toolbar = p.config; return s }(), usage: m.usage, now: m.now)
                }
            }
            save(bars.padding(14), "toolbar-\(suffix)", dir, dark)
            for page in SettingsPage.sidebar {
                let r = SettingsRoute()
                r.page = page
                save(SettingsView(model: m, route: r).frame(width: 900, height: page == .toolbar ? 1180 : page == .accounts ? 980 : page == .alerts ? 800 : 690),
                     "settings-\(page.rawValue.lowercased().replacingOccurrences(of: " ", with: "-"))-\(suffix)", dir, dark)
            }
            let me = m.state.accounts[1], server = MCPServer(name: "jira", transport: .http, url: "https://a.b", secretNames: ["Authorization"])
            save(AddAccountView(model: m, cancel: {}) { _ in }, "dialog-add-\(suffix)", dir, dark)
            save(SignInView(model: m, account: me) {}, "dialog-signed-in-\(suffix)", dir, dark)
            let fresh = Demo.model()
            fresh.pendingDesktop = fresh.state.accounts[0]
            save(PopoverView(model: fresh), "popover-switch-\(suffix)", dir, dark)
            fresh.cliStatus["personal"] = nil
            fresh.desktopIdentities["personal"] = nil
            fresh.openDesktops = []
            save(SignInView(model: fresh, account: me) {}, "dialog-sign-in-\(suffix)", dir, dark)
            save(RemoveView(model: m, account: m.state.accounts[0]) {}, "dialog-remove-\(suffix)", dir, dark)
            save(AddMCPView(model: m) {}, "dialog-add-mcp-\(suffix)", dir, dark)
            save(UninstallView(model: m) {}, "dialog-uninstall-\(suffix)", dir, dark)
            let empty = AppModel(paths: m.paths, state: AppState(), isDemo: true)
            save(PopoverView(model: empty), "popover-empty-\(suffix)", dir, dark)
            save(SettingsView(model: empty, route: SettingsRoute()).frame(width: 900, height: 660), "settings-empty-\(suffix)", dir, dark)
            save(EnableMCPView(model: m, server: server, account: me) {}, "dialog-enable-mcp-\(suffix)", dir, dark)
            m.desktopIdentities["work"] = .init(accountUUID: "b", signedIn: true)
            m.desktopIdentities["personal"] = .init(accountUUID: "b", signedIn: false)
            save(PopoverView(model: m), "popover-mix-up-\(suffix)", dir, dark)
            // The widest layout there is, in the smallest window.
            var wide = ToolbarConfig()
            wide.source = .both; wide.icon = .surface; wide.display = .barAndNumber; wide.reset = .both
            m.state.toolbar = wide
            let r = SettingsRoute()
            r.page = .toolbar
            save(SettingsView(model: m, route: r).frame(width: 820, height: 560), "settings-toolbar-wide-\(suffix)", dir, dark)
            m.state.toolbar.reset = .hidden
            m.state.toolbar.icon = .initial
            save(ToolbarLabel(state: m.state, usage: m.usage, now: m.now).padding(8), "toolbar-differ-\(suffix)", dir, dark)
            var same = m.state
            same.desktopAccountID = same.cliAccountID
            save(ToolbarLabel(state: same, usage: m.usage, now: m.now).padding(8), "toolbar-same-\(suffix)", dir, dark)
            m.pendingDesktop = m.state.accounts[0]
            m.shellIsOn = false
            save(PopoverView(model: m), "popover-confirm-\(suffix)", dir, dark)
        }
    }

    private static func save(_ view: some View, _ name: String, _ dir: URL, _ dark: Bool) {
        let shape = RoundedRectangle(cornerRadius: 12)
        let host = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor)).clipShape(shape)
            .overlay(shape.strokeBorder(.primary.opacity(0.12))))
        let w = NSWindow(contentRect: NSRect(origin: .init(x: -9000, y: -9000), size: host.fittingSize), styleMask: .borderless, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        w.contentView = host
        w.isOpaque = false
        w.backgroundColor = .clear
        w.setContentSize(host.fittingSize)
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date() + 0.3)
        // Twice the size, so the pictures are sharp on any display.
        let size = host.bounds.size
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2), bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
        rep.size = size
        host.cacheDisplay(in: host.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: dir.appending(path: "\(name).png"))
        w.close()
    }
}
