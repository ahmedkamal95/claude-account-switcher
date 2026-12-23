import SwiftUI
import SwitcherCore

enum SettingsPage: String, CaseIterable, Identifiable {
    case accounts = "Accounts", mcp = "MCP servers", toolbar = "Toolbar", desktop = "Desktop", cli = "Terminal", alerts = "Alerts", general = "General"
    case addAccount = "Add account"
    var id: String { rawValue }
    static let sidebar: [SettingsPage] = [.accounts, .mcp, .toolbar, .desktop, .cli, .alerts, .general]
    var icon: String {
        switch self {
        case .accounts, .addAccount: "person.2.fill"
        case .mcp: "puzzlepiece.extension.fill"
        case .toolbar: "menubar.rectangle"
        case .desktop: "desktopcomputer"
        case .cli: "terminal.fill"
        case .alerts: "bell.fill"
        case .general: "gearshape.fill"
        }
    }
    var subtitle: String {
        switch self {
        case .accounts, .addAccount: "Who you can switch between, and how each one signs in."
        case .mcp: "Choose which tools each account can use."
        case .toolbar: "What the menu bar item shows."
        case .desktop: "How Claude Desktop changes accounts."
        case .cli: "How claude in your terminal changes accounts."
        case .alerts: "When to tell you about limits."
        case .general: "Startup, refresh and shortcut."
        }
    }
}

@MainActor @Observable
final class SettingsRoute {
    enum Sheet: Identifiable, Equatable {
        case add, signIn(Account), remove(Account), addMCP, uninstall
        case enableMCP(MCPServer, Account), signInMCP(MCPServer, Account)
        var id: String {
            switch self {
            case .add: "add"
            case .addMCP: "addMCP"
            case .uninstall: "uninstall"
            case .signIn(let a): "in-\(a.id)"
            case .remove(let a): "out-\(a.id)"
            case .enableMCP(let m, let a): "on-\(m.name)-\(a.id)"
            case .signInMCP(let m, let a): "mcp-\(m.name)-\(a.id)"
            }
        }
    }
    var page = SettingsPage.accounts
    var sheet: Sheet?
}

struct SettingsView: View {
    @Bindable var model: AppModel
    @Bindable var route: SettingsRoute

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Color.line.frame(width: 1)
            ScrollView { page.padding(.horizontal, 32).padding(.top, 40).padding(.bottom, 32) }
                .frame(maxWidth: .infinity).background(Color.canvas)
        }
        .ignoresSafeArea()
        .frame(minWidth: 820, minHeight: 560)
        .sheet(item: $route.sheet) { sheet in
            let close = { route.sheet = nil }
            switch sheet {
            case .add: AddAccountView(model: model, cancel: close) { route.sheet = .signIn($0) }
            case .signIn(let a): SignInView(model: model, account: a, close: close)
            case .remove(let a): RemoveView(model: model, account: a, close: close)
            case .addMCP: AddMCPView(model: model, close: close)
            case .uninstall: UninstallView(model: model, close: close)
            case .enableMCP(let m, let a): EnableMCPView(model: model, server: m, account: a, close: close)
            case .signInMCP(let m, let a): SignInMCPView(model: model, server: m, account: a, close: close)
            }
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                HStack(spacing: -7) {
                    Ring(fraction: 0.7, color: AccountColor.purple.solid, width: 4).frame(width: 22, height: 22)
                    Ring(fraction: 0.4, color: AccountColor.teal.solid, width: 4).frame(width: 22, height: 22)
                }
                .accessibilityHidden(true)
                Text("Claude Switcher").font(.system(size: 14, weight: .semibold))
            }
            .padding(.horizontal, 10).padding(.bottom, 14)
            ForEach(SettingsPage.sidebar) { p in
                let on = route.page == p
                Button { route.page = p } label: {
                    HStack(spacing: 10) {
                        Image(systemName: p.icon).font(.system(size: 13)).frame(width: 20)
                        Text(p.rawValue).font(.system(size: 13, weight: on ? .semibold : .regular))
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(on ? Color.brand : .primary)
                    .padding(.horizontal, 10).frame(height: 34)
                    .background(RoundedRectangle(cornerRadius: 9).fill(on ? Color.brand.opacity(0.14) : .clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
            }
            Spacer()
        }
        .padding(.horizontal, 12).padding(.top, 52).padding(.bottom, 16)
        .frame(width: 204).background(Color.side)
    }

    private var page: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(route.page.rawValue).font(.system(size: 24, weight: .bold))
                    Text(route.page.subtitle).font(.system(size: 13)).foregroundStyle(.secondary)
                }
                Spacer()
                if route.page == .accounts && !model.state.accounts.isEmpty {
                    Button("Add account") { model.reloadChoices(); route.sheet = .add }.buttonStyle(Pill(.primary))
                } else if route.page == .mcp {
                    Button("Add MCP server") { route.sheet = .addMCP }.buttonStyle(Pill(.primary))
                }
            }
            if let text = model.problem { Problem(text: text) }
            switch route.page {
            case .accounts, .addAccount: AccountsPage(model: model, route: route)
            case .mcp: MCPPage(model: model, route: route)
            case .toolbar: ToolbarPage(model: model)
            case .desktop: desktop
            case .cli: terminal
            case .alerts: alerts
            case .general: GeneralPage(model: model, route: route)
            }
        }
        .frame(maxWidth: 720, alignment: .leading)
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private var desktop: some View {
        Card(note: "Side by side keeps the other account open, so its Code sessions keep running. When you sign in to a new account, keep only that Claude open, so the browser returns to the right one.") {
            Row("When switching") {
                Segments(label: "When switching", selection: $model.state.desktopMode,
                         options: [(.quitAndReopen, "Quit and reopen"), (.sideBySide, "Side by side")])
            }
            Row("Opening Claude from the Dock", detail: "Use the menu bar to open Claude with another account.", last: true) {
                if let a = model.state.accounts.first(where: { $0.desktopFolder == nil }) {
                    HStack(spacing: 7) { Avatar(account: a, size: 20); Text(a.name).font(.system(size: 13)) }
                } else { Text("Not in the list").font(.system(size: 13)).foregroundStyle(.secondary) }
            }
        }
    }

    @ViewBuilder private var terminal: some View {
        Card(note: "Adds one marked block to ~/.zshrc, and removes it when you turn this off. Open a new terminal window after changing it.") {
            SwitchRow("Terminal switching", detail: "claude starts with the active account.", last: true,
                      isOn: Binding(get: { model.shellIsOn }, set: { model.setShell($0) }))
        }
        Card("What accounts share") {
            SwitchRow("Skills and agents", detail: "Every account uses the ones in ~/.claude.", isOn: $model.state.shareSkills)
            Row("Plugins, MCP servers and session history", last: true) { Text("Separate").font(.system(size: 13)).foregroundStyle(.secondary) }
        }
    }

    @ViewBuilder private var alerts: some View {
        Card(note: "The app only tells you. It never switches accounts by itself.") {
            SwitchRow("At 80% used", isOn: $model.state.alerts.at80)
            SwitchRow("At 95% used", isOn: $model.state.alerts.at95)
            SwitchRow("When a limit you nearly used up resets", last: true, isOn: $model.state.alerts.onReset)
        }
    }
}

struct GeneralPage: View {
    @Bindable var model: AppModel
    @Bindable var route: SettingsRoute
    @State private var opensAtLogin = LoginItem.isOn
    private var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "development" }

    var body: some View {
        Card {
            SwitchRow("Open at login", isOn: Binding(get: { opensAtLogin }, set: { on in
                guard !model.isDemo else { return }
                do { try LoginItem.set(on) } catch { model.problem = error.localizedDescription }
                opensAtLogin = LoginItem.isOn
            }))
            Row("Refresh usage every") {
                Segments(label: "Refresh usage every", selection: $model.state.refreshMinutes, options: [2, 5, 10, 30].map { ($0, "\($0) min") })
            }
            Row("Keyboard shortcut", detail: "Opens the menu from anywhere.", last: true) {
                Choice(label: "Keyboard shortcut", selection: $model.state.hotKey, options: HotKeyChoice.allCases.map { ($0, $0.label) }, width: 130)
            }
        }
        Card("Privacy", note: "Claude Switcher \(version). An independent app, not made by Anthropic.") {
            Row("Your Claude logins", detail: "Claude Code keeps them in the macOS Keychain, and Claude Desktop in its own encrypted storage. This app never opens either one. It asks Claude Code whether you're signed in, and reads account ids and MCP server setup from Claude's settings files.", last: true) { EmptyView() }
        }
        Card {
            Row("Uninstall Claude Switcher", detail: "Deleting only the app keeps your accounts for next time. This removes them too.", last: true) {
                Button("Uninstall") { route.sheet = .uninstall }.buttonStyle(Pill(.danger))
            }
        }
    }
}

struct AccountsPage: View {
    @Bindable var model: AppModel
    @Bindable var route: SettingsRoute

    var body: some View {
        if let account = model.pendingDesktop, route.sheet == nil { DesktopConfirm(model: model, account: account) }
        ForEach($model.state.accounts) { $account in
            VStack(spacing: 8) {
                Card {
                    header(account)
                    Row("Name") { Field(prompt: "Name", text: Binding(get: { account.name }, set: { if !$0.isEmpty { account.name = $0 } })) }
                    Row("Colour") { ColorChoice(selection: $account.color) }
                    Row("CLI", detail: account.email) { cli(account) }
                    Row("Desktop") { desktop(account) }
                    Row("GitHub", detail: "Used by gh and the GitHub MCP in the terminal.") { GitHubChoice(model: model, selection: $account.githubUser) }
                    Row("Sign-in browser", last: true) { BrowserChoice(model: model, selection: $account.browser) }
                }
                MixUpNotice(model: model, account: account)
            }
        }
        if model.state.accounts.isEmpty {
            Card { Welcome(model: model) { model.reloadChoices(); route.sheet = .add } }
        }
    }

    private func header(_ account: Account) -> some View {
        let i = model.state.accounts.firstIndex(of: account) ?? 0
        return HStack(spacing: 12) {
            Avatar(account: account, size: 40)
            VStack(alignment: .leading, spacing: 1) {
                Text(account.name).font(.system(size: 15, weight: .semibold))
                Text(account.email ?? "Not signed in yet").font(.system(size: 12)).foregroundStyle(.secondary)
            }
            .lineLimit(1)
            Spacer()
            if i > 0 { icon("chevron.up", "Move \(account.name) up") { model.move(account, by: -1) } }
            if i < model.state.accounts.count - 1 { icon("chevron.down", "Move \(account.name) down") { model.move(account, by: 1) } }
            Button("Remove") { route.sheet = .remove(account) }.buttonStyle(Pill(.danger))
        }
        .padding(16).overlay(alignment: .bottom) { Color.line.frame(height: 1) }
    }

    private func icon(_ name: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name).font(.system(size: 11, weight: .semibold)).frame(width: 30, height: 30)
                .background(RoundedRectangle(cornerRadius: 9).fill(Color.field)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel(label)
    }

    @ViewBuilder private func cli(_ account: Account) -> some View {
        HStack(spacing: 10) {
            switch model.cliStatus[account.id]?.loggedIn {
            case true?: Chip(text: "Signed in", color: .good)
            case false?: Chip(text: "Signed out", color: .warningText)
            case nil: ProgressView().controlSize(.small)
            }
            Button(model.cliStatus[account.id]?.loggedIn == true ? "Change" : "Sign in") { route.sheet = .signIn(account) }.buttonStyle(Pill(.soft))
        }
    }

    @ViewBuilder private func desktop(_ account: Account) -> some View {
        HStack(spacing: 10) {
            switch model.desktopSignIn(account) {
            case .signedOut: Chip(text: "Signed out", color: .warningText)
            case .matches: Chip(text: "Signed in", color: .good)
            case .belongsTo, .someoneElse: Chip(text: "Different account", color: .warningText)
            case .unverified: Chip(text: "Signed in", color: .secondary)
            }
            Button(model.openDesktops.contains(account.id) ? "Show Claude" : "Open Claude") { model.choose(account, .desktop) }.buttonStyle(Pill(.soft))
        }
    }
}

struct DesktopConfirm: View {
    let model: AppModel
    let account: Account
    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Switch Desktop to \(account.name)?").font(.system(size: 13, weight: .semibold))
                Text(model.switchDetail(account)).font(.system(size: 12)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Button("Cancel") { model.pendingDesktop = nil }.buttonStyle(Pill(.soft))
            Button("Switch") { model.confirmDesktop() }.buttonStyle(Pill(.primary))
        }
        .padding(14).background(RoundedRectangle(cornerRadius: 12).fill(Color.brand.opacity(0.10)))
    }
}

struct ColorChoice: View {
    @Binding var selection: AccountColor
    var body: some View {
        HStack(spacing: 6) {
            ForEach(AccountColor.allCases, id: \.self) { c in
                Button { selection = c } label: {
                    Circle().fill(c.solid).frame(width: 18, height: 18)
                        .padding(4).overlay(Circle().strokeBorder(selection == c ? c.solid : .clear, lineWidth: 2)).contentShape(Circle())
                }
                .buttonStyle(.plain).accessibilityLabel(c.title).accessibilityAddTraits(selection == c ? .isSelected : [])
            }
        }
    }
}

struct GitHubChoice: View {
    let model: AppModel
    @Binding var selection: String?
    var body: some View {
        let users = Array(Set(model.githubUsers + [selection].compactMap { $0 })).sorted()
        Choice(label: "GitHub", selection: $selection, options: [(nil, "Mac default")] + users.map { ($0, $0) })
    }
}

struct BrowserChoice: View {
    let model: AppModel
    @Binding var selection: BrowserProfile?
    var body: some View {
        // A saved choice can come from an older version, so compare what it opens, not every field.
        let known = model.browserProfiles
        let saved = [selection].compactMap { $0 }.filter { s in !known.contains(s) }
        Choice(label: "Sign-in browser", selection: $selection, options: [(nil, "Mac default")] + (known + saved).map { ($0, $0.label) })
    }
}

struct ToolbarPage: View {
    @Bindable var model: AppModel
    private var c: Binding<ToolbarConfig> { $model.state.toolbar }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            bar(model.state.toolbar, .center).padding(.vertical, 16).padding(.horizontal, 16)
                .background(RoundedRectangle(cornerRadius: 14).fill(Color.brand.opacity(0.10)))
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible())], spacing: 10) {
                preset(.minimal, "Minimal"); preset(.standard, "Standard")
                preset(.detailed, "Detailed"); preset(.both, "CLI and Desktop")
            }
        }
        Card("Account", note: "CLI and Desktop shows one account when both use the same one. When they differ, it shows two, each with a CLI or Desktop icon.") {
            Row("Show") {
                Choice(label: "Show", selection: c.source, options: [(.cli, "CLI account"), (.desktop, "Desktop account"), (.both, "CLI and Desktop"), (.highest, "Highest usage")])
            }
            Row("Name") { Segments(label: "Name", selection: c.name, options: [(.full, "Full"), (.short, "First 4 letters"), (.hidden, "Hidden")]) }
            Row("Icon", last: true) { Segments(label: "Icon", selection: c.icon, options: [(.initial, "Initial"), (.surface, "Desktop or CLI"), (.hidden, "Hidden")]) }
        }
        Card("Usage") {
            SwitchRow("5-hour limit", isOn: c.showFiveHour)
            SwitchRow("7-day limit", isOn: c.showSevenDay)
            SwitchRow("\"5h\" and \"7d\" labels", isOn: c.showLabels)
            Row("Display as") { Segments(label: "Display as", selection: c.display, options: [(.number, "Number"), (.bar, "Bar"), (.ring, "Ring"), (.barAndNumber, "Both")]) }
            Row("Count", last: true) { Segments(label: "Count", selection: c.count, options: [(.used, "Used"), (.remaining, "Remaining")]) }
        }
        Card("Reset time") {
            Row("Show reset for") { Segments(label: "Show reset for", selection: c.reset, options: [(.hidden, "None"), (.fiveHour, "5 hours"), (.sevenDay, "7 days"), (.both, "Both")]) }
            Row("Format", last: true) { Segments(label: "Format", selection: c.resetFormat, options: [(.timeLeft, "Time left"), (.clock, "Clock time")]) }
        }
        Card("Look", note: "macOS hides menu bar items that don't fit. If this one disappears, choose a shorter layout.") {
            Row("Colour", last: true) {
                Segments(label: "Colour", selection: c.look, options: [(.account, "Account"), (.warnings, "Warnings only"), (.mono, "Black and white")])
            }
        }
    }

    private func bar(_ config: ToolbarConfig, _ alignment: Alignment) -> some View {
        var s = model.state
        s.toolbar = config
        return ShrinkToFit(alignment: alignment) { ToolbarLabel(state: s, usage: model.usage, now: model.now) }.accessibilityHidden(true)
    }

    private func preset(_ p: ToolbarConfig.Preset, _ title: String) -> some View {
        let on = model.state.toolbar.preset == p
        return Button { model.state.toolbar = p.config } label: {
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Text(title).font(.system(size: 13, weight: .semibold))
                    Spacer()
                    if on { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.brand) }
                }
                bar(p.config, .leading)
            }
            .padding(14).background(RoundedRectangle(cornerRadius: 12).fill(Color.card))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(on ? Color.brand : Color.line, lineWidth: on ? 2 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel(title).accessibilityAddTraits(on ? .isSelected : [])
    }
}
