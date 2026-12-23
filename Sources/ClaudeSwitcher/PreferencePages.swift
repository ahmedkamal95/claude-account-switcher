import SwiftUI
import UniformTypeIdentifiers
import SwitcherCore

struct GeneralPage: View {
    @Bindable var model: AppModel
    @Bindable var route: SettingsRoute
    @State private var login = LoginItem.state

    var body: some View {
        Card {
            Row("Appearance") {
                Segments(label: "Appearance", selection: $model.state.theme, options: [(.system, "Follow system"), (.light, "Light"), (.dark, "Dark")])
            }
            SwitchRow("Open at login", isOn: Binding(get: { login != .off }, set: setLogin))
            if login == .needsApproval {
                Row("macOS needs your permission", detail: "In Login Items, turn on Claude Switcher.") {
                    Button("Open System Settings") { LoginItem.openSettings() }.buttonStyle(Pill(.primary))
                }
            }
            Row("Refresh usage every", last: true) {
                Segments(label: "Refresh usage every", selection: $model.state.refreshMinutes, options: [2, 5, 10, 30].map { ($0, "\($0) min") })
            }
        }
        // The permission is given in System Settings, so look again when the person comes back.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in login = LoginItem.state }
        UpdatesCard(model: model)
        Card("Privacy", note: "An independent app, not made by Anthropic.") {
            Row("Your Claude logins", detail: "Claude Code keeps them in the macOS Keychain, and Claude Desktop in its own encrypted storage. This app checks whether you're signed in, but never reads the logins themselves. It also reads account ids and MCP server setup from Claude's settings files.", last: true) { EmptyView() }
        }
        Card {
            Row("Uninstall Claude Switcher", detail: "Deleting only the app keeps your accounts for next time. This removes them too.", last: true) {
                Button("Uninstall") { route.sheet = .uninstall }.buttonStyle(Pill(.danger))
            }
        }
    }

    private func setLogin(_ on: Bool) {
        guard !model.isDemo else { login = on ? .on : .off; return }
        model.problem = nil
        do { try LoginItem.set(on) } catch { model.problem = "Open at login couldn't be changed. \(error.localizedDescription)" }
        login = LoginItem.state
    }
}

struct UpdatesCard: View {
    @Bindable var model: AppModel

    var body: some View {
        let u = model.updater
        Card("Updates", note: "Looks on GitHub when the app opens and once a day. Nothing about you, your accounts or this Mac is sent.") {
            Row("Version \(Updater.version)", detail: detail) {
                HStack(spacing: 10) {
                    if u.isBusy { ProgressView().controlSize(.small) }
                    if let release = u.release {
                        Button("What's new") { NSWorkspace.shared.open(release.page) }.buttonStyle(Pill(.soft))
                        Button("Update") { Task { await u.install() } }.buttonStyle(Pill(.primary)).disabled(u.isBusy)
                    } else {
                        Button("Check now") { Task { await model.checkForUpdate() } }.buttonStyle(Pill(.soft)).disabled(u.isBusy)
                    }
                }
            }
            Row("New versions", last: true) {
                Segments(label: "New versions", selection: $model.state.updates,
                         options: [(.automatic, "Install automatically"), (.notify, "Tell me"), (.manual, "Only when I check")])
            }
        }
    }

    private var detail: String? {
        let u = model.updater
        switch u.phase {
        case .checking: return "Checking…"
        case .downloading: return "Downloading version \(u.release?.version ?? "")…"
        case .installing: return "Checking and installing. The app will restart."
        case .upToDate: return "You have the newest version."
        case .available: return "Version \(u.release?.version ?? "") is available. The app restarts after updating."
        case .failed(let text): return text
        case .idle: return model.state.lastUpdateCheck.map { "Last checked \($0.formatted(date: .abbreviated, time: .shortened))." }
        }
    }
}

struct DesktopPage: View {
    @Bindable var model: AppModel
    private var app: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: DesktopController.bundleID) }

    var body: some View {
        if app == nil && !model.isDemo {
            Card {
                Row("Claude Desktop isn't installed", detail: "You can still switch accounts in the terminal.", last: true) {
                    Button("Get Claude") { NSWorkspace.shared.open(URL(string: "https://claude.com/download")!) }.buttonStyle(Pill(.soft))
                }
            }
        }
        Card(note: model.state.desktopMode == .sideBySide
             ? "Both accounts stay open, so Code sessions keep running. When you sign in to a new account, keep only that Claude open, so the browser returns to the right one."
             : "One Claude is open at a time. Code sessions running in the one that closes will stop.") {
            Row("When switching", last: model.state.desktopMode == .sideBySide) {
                Segments(label: "When switching", selection: $model.state.desktopMode,
                         options: [(.quitAndReopen, "Quit and reopen"), (.sideBySide, "Side by side")])
            }
            if model.state.desktopMode == .quitAndReopen {
                SwitchRow("Ask before closing Claude", last: true, isOn: $model.state.asksBeforeClosingDesktop)
            }
        }
        Card {
            Row("Opening Claude from the Dock", detail: "Use the menu bar to open Claude with another account.", last: true) {
                if let a = model.state.accounts.first(where: { $0.desktopFolder == nil }) {
                    HStack(spacing: 7) { Avatar(account: a, size: 20); Text(a.name).font(.system(size: 13)) }
                } else { Text("Not in the list").font(.system(size: 13)).foregroundStyle(.secondary) }
            }
        }
    }
}

struct TerminalPage: View {
    @Bindable var model: AppModel

    var body: some View {
        if model.cli.executable == nil && !model.isDemo {
            Card {
                Row("Claude Code isn't installed", detail: "It's needed for usage, sign-in and switching in the terminal.", last: true) {
                    Button("How to install") { NSWorkspace.shared.open(URL(string: "https://code.claude.com/docs/en/setup")!) }.buttonStyle(Pill(.soft))
                }
            }
        }
        Card(note: "Terminal switching adds one marked block to ~/.zshrc, and removes it when you turn this off. Open a new terminal window after changing it.") {
            SwitchRow("Terminal switching", detail: "claude starts with the active account.",
                      isOn: Binding(get: { model.shellIsOn }, set: { model.setShell($0) }))
            Row("Active account", detail: "Used by new sessions. Open ones keep theirs.", last: model.claudeVersion == nil) {
                if model.state.accounts.isEmpty { Text("None").font(.system(size: 13)).foregroundStyle(.secondary) } else {
                    Choice(label: "Active account", selection: Binding(get: { model.state.cliAccountID }, set: { id in
                        if let a = model.state.account(id) { model.choose(a, .cli) }
                    }), options: model.state.accounts.map { ($0.id, $0.name) }, width: 160)
                }
            }
            if let v = model.claudeVersion { Row("Claude Code", last: true) { Text("Version \(v)").font(.system(size: 13)).foregroundStyle(.secondary) } }
        }
        Card(note: "MCP servers and plugins are chosen for each account on the MCP servers page.") {
            SwitchRow("Share skills and agents", detail: "Every account uses the ones in ~/.claude.", last: true, isOn: $model.state.shareSkills)
        }
    }
}

struct AlertsPage: View {
    @Bindable var model: AppModel

    var body: some View {
        Card {
            Row("Notifications", detail: permission) {
                if model.isAskingForNotifications { ProgressView().controlSize(.small) } else { switch model.notifications {
                case .allowed: Chip(text: "Allowed", color: .good)
                case .denied: Button("Open System Settings") { Notifier.openSettings() }.buttonStyle(Pill(.primary))
                case .refusedByMac: EmptyView()
                default: Button("Allow") { Task { await model.askForNotifications() } }.buttonStyle(Pill(.primary))
                } }
            }
            SwitchRow("Play a sound", isOn: $model.state.alerts.sound)
            if model.state.alerts.sound {
                Row("Sound", detail: "Used for every notification from this app.") {
                    HStack(spacing: 8) {
                        if let file = model.state.alerts.soundFile {
                            Button { AlertSound.play(file, model.paths) } label: { Image(systemName: "play.fill") }
                                .buttonStyle(Pill(.soft)).accessibilityLabel("Play the sound")
                        }
                        Choice(label: "Sound", selection: Binding(get: { model.state.alerts.soundFile }, set: pickSound), options: sounds, width: 170)
                    }
                }
            }
            Row("Test", detail: "Sends a sample alert with your settings.", last: true) {
                Button("Send test") { Task { await model.sendTestNotification() } }.buttonStyle(Pill(.soft)).disabled([.denied, .refusedByMac].contains(model.notifications) || model.isAskingForNotifications)
            }
        }
        .task { if !model.isDemo { await model.askForNotifications() } }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            guard !model.isDemo else { return }
            Task { await model.askForNotifications() }
        }
        Card("When to tell you", note: "The first level is also where the toolbar and menu turn orange. The app only tells you. It never switches accounts by itself.") {
            level("First alert", $model.state.alerts.firstOn, Binding(get: { model.state.alerts.first }, set: {
                model.state.alerts.first = $0
                if model.state.alerts.second <= $0 { model.state.alerts.second = min(100, $0 + 5) }
            }), Array(stride(from: 50, through: 95, by: 5)))
            level("Second alert", $model.state.alerts.secondOn, $model.state.alerts.second,
                  Array(stride(from: model.state.alerts.first + 5, through: 100, by: 5)))
            SwitchRow("When a nearly full limit resets", last: true, isOn: $model.state.alerts.onReset)
        }
        Card("Limits") {
            SwitchRow("5-hour limit", isOn: $model.state.alerts.fiveHour)
            SwitchRow("7-day limit", last: true, isOn: $model.state.alerts.sevenDay)
        }
        if model.state.accounts.count > 1 {
            Card("Accounts") {
                ForEach(model.state.accounts) { a in
                    SwitchRow(a.name, last: a.id == model.state.accounts.last?.id, isOn: Binding(get: { !model.state.alerts.muted.contains(a.id) }, set: {
                        if $0 { model.state.alerts.muted.remove(a.id) } else { model.state.alerts.muted.insert(a.id) }
                    }))
                }
            }
        }
    }

    private static let chooseFile = "choose"

    private var sounds: [(String?, String)] {
        var list: [(String?, String)] = [(nil, "Mac default")]
        let names = AlertSound.all.map { $0.deletingPathExtension().lastPathComponent }
        if let now = model.state.alerts.soundFile, !names.contains(AlertSound.title(now)) { list.append((now, AlertSound.title(now))) }
        // The chosen one is stored by its file name, and the others by the name macOS gives them.
        list += names.map { n in (model.state.alerts.soundFile.flatMap { AlertSound.title($0) == n ? $0 : nil } ?? n, n) }
        return list + [(Self.chooseFile, "Choose a file…")]
    }

    private func pickSound(_ choice: String?) {
        if choice == Self.chooseFile {
            let panel = NSOpenPanel()
            panel.allowedContentTypes = [.audio]
            panel.message = "Choose a sound of 30 seconds or less."
            guard panel.runModal() == .OK, let url = panel.url else { return }
            Task { await model.useSound(url) }
        } else if choice != model.state.alerts.soundFile || choice == nil {
            Task { await model.useSound(choice.map { AlertSound.included.appending(path: "\($0).aiff") }) }
        }
    }

    private var permission: String? {
        if model.isAskingForNotifications { return "Click Allow in the macOS question. It may be in Notification Center." }
        return switch model.notifications {
        case .denied: "They're off for Claude Switcher in macOS."
        case .allowed: nil
        case .refusedByMac: "Move Claude Switcher to the Applications folder, then open it again."
        default: "macOS will ask for your permission."
        }
    }

    private func level(_ title: String, _ isOn: Binding<Bool>, _ value: Binding<Int>, _ options: [Int]) -> some View {
        Row(title) {
            HStack(spacing: 12) {
                Choice(label: "\(title) level", selection: value, options: options.map { ($0, "\($0)% used") }, width: 124)
                Toggle(title, isOn: isOn).toggleStyle(Switch())
            }
        }
    }
}

struct ShortcutsPage: View {
    @Bindable var model: AppModel
    private let rows: [(ShortcutAction, String, String?)] = [
        (.openMenu, "Open the menu", nil),
        (.nextCLI, "Next CLI account", "Switches new terminal sessions to the next account."),
        (.nextDesktop, "Next Desktop account", "Asks first if Claude has to close."),
        (.refresh, "Refresh usage", nil),
    ]

    var body: some View {
        Card(note: "Click a field, then press the keys. Use ⌘, ⌥ or ⌃ with another key. Press Esc to cancel.") {
            ForEach(rows, id: \.0) { action, title, detail in
                Row(title, detail: model.refusedShortcuts.contains(action) ? "Another app already uses these keys." : detail, last: action == rows.last?.0) {
                    ShortcutField(title: title, shortcut: Binding(get: { model.state[action] }, set: { new in
                        // The same keys can only do one thing.
                        var all = model.state.shortcuts.filter { new == nil || $0.value.keyCode != new!.keyCode || $0.value.modifiers != new!.modifiers }
                        all[action.rawValue] = new
                        model.state.shortcuts = all
                    }), recording: { on in _ = model.onShortcutsChange(on ? [:] : model.state.shortcuts) })
                }
            }
        }
    }
}

/// Click it, then press the keys.
struct ShortcutField: View {
    let title: String
    @Binding var shortcut: Shortcut?
    /// Called around recording, so keys that are already in use can be pressed again.
    let recording: (Bool) -> Void
    @State private var monitor: Any?
    @State private var hint: String?

    var body: some View {
        ZStack(alignment: .trailing) {
            Button { monitor == nil ? start() : stop() } label: {
                Text(monitor != nil ? hint ?? "Press keys…" : shortcut?.label ?? "Click to set")
                    .font(.system(size: 13, weight: shortcut != nil && monitor == nil ? .semibold : .regular))
                    .foregroundStyle(monitor != nil ? Color.brand : shortcut == nil ? .secondary : .primary)
                    .lineLimit(1).padding(.horizontal, 24).frame(width: 170, height: 30)
                    .background(RoundedRectangle(cornerRadius: 9).fill(Color.field))
                    .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(monitor != nil ? Color.brand : .clear, lineWidth: 1.5))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityLabel(title).accessibilityValue(shortcut?.label ?? "Not set")
            Button { stop(); shortcut = nil } label: {
                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary).frame(width: 28, height: 30).contentShape(Rectangle())
            }
            .buttonStyle(.plain).opacity(shortcut == nil ? 0 : 1).disabled(shortcut == nil).accessibilityLabel("Clear \(title)")
        }
        .onDisappear(perform: stop)
    }

    private func start() {
        hint = nil
        recording(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown]) { e in
            // A click anywhere ends it. The click itself still counts, except on this field, which would start again.
            if e.type == .leftMouseDown { DispatchQueue.main.async { stop() }; return e }
            if e.keyCode == 53 { stop(); return nil }
            guard let new = Shortcut(e) else { return nil }
            guard new.isUsable else { hint = "Add ⌘, ⌥ or ⌃"; return nil }
            stop()
            shortcut = new
            return nil
        }
    }

    private func stop() {
        guard let m = monitor else { return }
        NSEvent.removeMonitor(m)
        monitor = nil
        recording(false)
    }
}
