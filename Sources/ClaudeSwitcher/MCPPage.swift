import SwiftUI
import SwitcherCore

struct MCPPage: View {
    @Bindable var model: AppModel
    @Bindable var route: SettingsRoute
    private let column: CGFloat = 78

    var body: some View {
        Card("MCP servers", note: "Changes apply to new sessions. Tools connected in claude.ai follow each account by themselves." + desktopNote) {
            columns
            if model.allMCPServers.isEmpty {
                Row("No MCP servers yet", detail: "Add one, then choose which accounts use it.", last: true) { EmptyView() }
            }
            ForEach(model.allMCPServers) { server in
                line(server.name, server.summary, last: server.id == model.allMCPServers.last?.id) { a in
                    toggle("\(a.id)/\(server.name)", "\(server.name) for \(a.name)", isOn: model.hasMCP(server, a)) { on in
                        if on && !server.secretNames.isEmpty { route.sheet = .enableMCP(server, a) }
                        else { Task { await model.setMCP(server, on: on, for: a) } }
                    }
                } menu: {
                    if server.transport != .stdio && server.secretNames.isEmpty && server.references.isEmpty {
                        ForEach(model.state.accounts.filter { model.hasMCP(server, $0) }) { a in
                            Button("Sign in for \(a.name)") { route.sheet = .signInMCP(server, a) }
                        }
                    }
                    Button("Remove from every account", role: .destructive) { Task { await model.forgetMCP(server) } }
                }
            }
        }
        Card("Plugins", note: "Plugins can bring their own MCP servers. Turning one on in an account installs it there if needed.") {
            columns
            if model.allPlugins.isEmpty { Row("No plugins found", last: true) { EmptyView() } }
            ForEach(model.allPlugins) { p in
                line(p.name, p.hasMCP ? "Includes MCP servers" : p.marketplace, last: p.id == model.allPlugins.last?.id) { a in
                    toggle("\(a.id)/\(p.id)", "\(p.name) for \(a.name)", isOn: model.hasPlugin(p, a)) { on in
                        Task { await model.setPlugin(p, on: on, for: a) }
                    }
                } menu: { EmptyView() }
            }
        }
        .task { await model.loadPlugins() }
    }

    /// An account can use Claude's standard Desktop folder and its own CLI folder.
    private var desktopNote: String {
        guard let a = model.state.accounts.first(where: { $0.desktopFolder == nil && $0.cliFolder != nil }) else { return "" }
        let owner = model.state.accounts.first { $0.cliFolder == nil }?.name
        return " For \(a.name), this page changes the terminal only. Its Desktop shares " + (owner.map { "\($0)'s tools" } ?? "Claude's standard tools") + ", because its Code sessions are kept there."
    }

    private var columns: some View {
        HStack(spacing: 0) {
            Spacer()
            ForEach(model.state.accounts) { a in
                VStack(spacing: 4) {
                    Avatar(account: a, size: 24)
                    Text(a.name).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
                .frame(width: column)
            }
            Color.clear.frame(width: 26, height: 1)
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .overlay(alignment: .bottom) { Color.line.frame(height: 1) }
    }

    private func line(_ title: String, _ detail: String, last: Bool, @ViewBuilder cell: @escaping (Account) -> some View,
                      @ViewBuilder menu: () -> some View) -> some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .medium))
                Text(detail).font(.system(size: 12)).foregroundStyle(.secondary).truncationMode(.middle)
            }
            .lineLimit(1)
            Spacer(minLength: 12)
            ForEach(model.state.accounts) { cell($0).frame(width: column) }
            Menu { menu() } label: { Image(systemName: "ellipsis").frame(width: 26, height: 26).contentShape(Rectangle()) }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                .opacity(menu() is EmptyView ? 0 : 1).accessibilityHidden(menu() is EmptyView).accessibilityLabel("More for \(title)")
        }
        .padding(.horizontal, 16).frame(minHeight: 52)
        .overlay(alignment: .bottom) { if !last { Color.line.frame(height: 1).padding(.leading, 16) } }
    }

    @ViewBuilder private func toggle(_ key: String, _ label: String, isOn: Bool, set: @escaping @MainActor (Bool) -> Void) -> some View {
        if model.busy.contains(key) { ProgressView().controlSize(.small) } else {
            Toggle(label, isOn: Binding(get: { isOn }, set: { on in set(on) })).toggleStyle(Switch())
        }
    }
}

struct AddMCPView: View {
    @Bindable var model: AppModel
    let close: () -> Void
    @State private var name = ""
    @State private var transport = MCPServer.Transport.http
    @State private var address = ""
    @State private var secrets = ""
    @State private var error: String?

    private var offered: [MCPServer] { MCPServer.catalog.filter { c in !model.allMCPServers.contains { $0.name == c.name } } }

    var body: some View {
        Dialog(title: "Add MCP server", detail: "It starts off. Turn it on for the accounts that need it.", width: 520) {
            if !offered.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Popular").font(.system(size: 13, weight: .semibold))
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                        ForEach(offered) { server in
                            Button { add(server) } label: { Label(server.name.capitalized, systemImage: "plus").frame(maxWidth: .infinity) }.buttonStyle(Pill(.soft))
                        }
                    }
                }
            }
            Card("Your own") {
                Row("Name") { Field(prompt: "my-server", text: $name, width: 260) }
                Row("Type") { Segments(label: "Type", selection: $transport, options: [(.http, "Web (HTTP)"), (.sse, "Web (SSE)"), (.stdio, "On this Mac")]) }
                Row(transport == .stdio ? "Command" : "Address") {
                    Field(prompt: transport == .stdio ? "npx -y my-mcp-package" : "https://example.com/mcp", text: $address, width: 300)
                }
                Row(transport == .stdio ? "Secret variables" : "Secret headers", detail: "Names only, separated by commas.", last: true) {
                    Field(prompt: transport == .stdio ? "API_KEY" : "Authorization", text: $secrets, width: 200)
                }
            }
            Text("You'll enter each account's own values when you turn it on.").font(.system(size: 12)).foregroundStyle(.secondary)
            if let error { Problem(text: error) }
        } buttons: {
            Button("Cancel", action: close).buttonStyle(Pill(.soft)).keyboardShortcut(.cancelAction)
            Button("Add") { add(custom) }.buttonStyle(Pill(.primary)).keyboardShortcut(.defaultAction)
        }
    }

    private var custom: MCPServer {
        let names = secrets.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let text = address.trimmingCharacters(in: .whitespaces)
        guard transport == .stdio else { return MCPServer(name: name, transport: transport, url: text, secretNames: names) }
        let parts = ShellWords.split(text)
        return MCPServer(name: name, transport: .stdio, command: parts.first, args: Array(parts.dropFirst()), secretNames: names)
    }

    private func add(_ server: MCPServer) {
        if let problem = server.problem { error = problem; return }
        if model.allMCPServers.contains(where: { $0.name == server.name }) { error = "You already have a server called \(server.name)."; return }
        model.state.mcpLibrary.append(server)
        close()
    }
}

struct EnableMCPView: View {
    @Bindable var model: AppModel
    let server: MCPServer
    let account: Account
    let close: () -> Void
    @State private var values: [String: String] = [:]
    @State private var error: String?

    var body: some View {
        Dialog(title: "Turn on \(server.name) for \(account.name)",
               detail: "Claude Code saves these in this account's settings file on this Mac. Claude Switcher doesn't keep a copy.") {
            Card {
                ForEach(server.secretNames, id: \.self) { n in
                    Row(n, last: n == server.secretNames.last) {
                        Field(prompt: "Value", text: Binding(get: { values[n] ?? "" }, set: { values[n] = $0 }), secret: true, width: 240)
                    }
                }
            }
            if let error { Problem(text: error) }
        } buttons: {
            Button("Cancel", action: close).buttonStyle(Pill(.soft)).keyboardShortcut(.cancelAction)
            Button("Turn on") {
                let clean = values.mapValues { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                if server.secretNames.contains(where: { (clean[$0] ?? "").isEmpty }) { error = "Fill in every value first."; return }
                Task { await model.setMCP(server, on: true, for: account, values: clean); close() }
            }
            .buttonStyle(Pill(.primary)).keyboardShortcut(.defaultAction)
        }
    }
}

struct SignInMCPView: View {
    @Bindable var model: AppModel
    let server: MCPServer
    let account: Account
    let close: () -> Void
    @State private var signIn = SignIn()

    var body: some View {
        Dialog(title: "Sign in to \(server.name)", detail: "This sign-in is only for \(account.name).") {
            LinkStep(model: model, account: account, signIn: signIn, target: .mcp(server.name), icon: "puzzlepiece.extension.fill",
                     title: server.name, idle: "Uses the server's own sign-in page.", done: "Signed in.")
        } buttons: { Button("Done", action: close).buttonStyle(Pill(.primary)).keyboardShortcut(.defaultAction) }
        .onDisappear { signIn.cancel() }
    }
}
