import SwiftUI
import SwitcherCore

struct AddAccountView: View {
    @Bindable var model: AppModel
    let cancel: () -> Void
    let done: (Account) -> Void
    @State private var name = ""
    @State private var color = AccountColor.teal
    @State private var github: String?
    @State private var browser: BrowserProfile?
    @State private var useStandard = false
    @State private var error: String?

    var body: some View {
        Dialog(title: "Add account", detail: "Next, you'll sign in through Claude itself.") {
            Card {
                Row("Name") { Field(prompt: "Personal", text: $name) }
                Row("Colour") { ColorChoice(selection: $color) }
                Row("Sign-in browser", detail: "Where the sign-in page opens.") { BrowserChoice(model: model, selection: $browser) }
                Row("GitHub", detail: "Used by gh and the GitHub MCP in the terminal.", last: !model.standardIsFree) { GitHubChoice(model: model, selection: $github) }
                if model.standardIsFree {
                    SwitchRow("Use the Claude already on this Mac", detail: "Keeps its current sign-in, settings and history.", last: true, isOn: $useStandard)
                }
            }
            if let error { Problem(text: error) }
        } buttons: {
            Button("Cancel", action: cancel).buttonStyle(Pill(.soft)).keyboardShortcut(.cancelAction)
            Button("Continue", action: create).buttonStyle(Pill(.primary)).keyboardShortcut(.defaultAction)
        }
    }

    private func create() {
        let clean = name.trimmingCharacters(in: .whitespaces)
        if clean.isEmpty { error = "Enter a name first."; return }
        if model.state.accounts.contains(where: { $0.name.lowercased() == clean.lowercased() }) {
            error = "You already have an account called \(clean)."
            return
        }
        if let account = model.addAccount(name: clean, color: color, github: github, browser: browser, useStandard: useStandard && model.standardIsFree) { done(account) }
        else { error = model.problem }
    }
}

/// One sign-in step: start it, then open or copy the link Claude Code gives.
struct LinkStep: View {
    let model: AppModel
    let account: Account
    let signIn: SignIn
    let target: SignIn.Target
    let icon: String
    let title: String
    let idle: String
    let done: String
    @State private var copied = false
    @State private var note: String?
    @State private var isOpening = false

    var body: some View {
        StepBox(icon: icon, title: title, detail: detail) {
            switch signIn.phase {
            case .idle, .failed: Button("Sign in") { signIn.start(account, target, model: model) }.buttonStyle(Pill(.primary))
            case .starting: ProgressView().controlSize(.small)
            case .waiting(let url):
                Button(copied ? "Copied" : "Copy link") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(url.absoluteString, forType: .string)
                    copied = true
                }
                .buttonStyle(Pill(.soft))
                Button(isOpening ? "Opening…" : "Open") {
                    isOpening = true
                    Task { note = await model.open(url, for: account); isOpening = false }
                }
                .buttonStyle(Pill(.primary)).disabled(isOpening)
            case .done: Image(systemName: "checkmark.circle.fill").font(.system(size: 18)).foregroundStyle(Color.good).accessibilityLabel("Signed in")
            }
        }
    }

    private var detail: String {
        switch signIn.phase {
        case .idle: idle
        case .starting: "Getting the link…"
        case .waiting: note ?? "Sign in as \(account.name) in \(account.browser?.label ?? "your browser"). Wrong profile? Copy the link into the right one."
        case .done: done
        case .failed(let text): text
        }
    }
}

struct StepBox<Trailing: View>: View {
    let icon: String
    let title: String
    let detail: String
    @ViewBuilder var trailing: Trailing
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 17)).frame(width: 26).foregroundStyle(Color.brand)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .semibold))
                Text(detail).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            trailing
        }
        .padding(14).background(RoundedRectangle(cornerRadius: 12).fill(Color.card))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.line))
    }
}

struct SignInView: View {
    @Bindable var model: AppModel
    let account: Account
    let close: () -> Void
    @State private var signIn = SignIn()

    var body: some View {
        // The list has the latest folders and email; the copy passed in may be older.
        let current = model.state.account(account.id) ?? account
        Dialog(title: "Sign in to \(current.name)", detail: "CLI and Desktop each need their own sign-in.") {
            VStack(spacing: 10) {
                LinkStep(model: model, account: current, signIn: signIn, target: .claude, icon: "terminal.fill", title: "CLI",
                         idle: model.cliStatus[current.id]?.loggedIn == true ? "Signed in as \(current.email ?? current.name)." : "Uses Claude Code's own sign-in.",
                         done: "Signed in as \(current.email ?? current.name).")
                StepBox(icon: "desktopcomputer", title: "Desktop", detail: desktopDetail(current)) {
                    Button(model.openDesktops.contains(current.id) ? "Show Claude" : "Open Claude") { model.choose(current, .desktop) }.buttonStyle(Pill(.soft))
                }
                if model.pendingDesktop?.id == current.id { DesktopConfirm(model: model, account: current) }
                MixUpNotice(model: model, account: current, isAlone: true)
                if let text = model.problem { Problem(text: text) }
            }
        } buttons: { Button("Done", action: close).buttonStyle(Pill(.primary)).keyboardShortcut(.defaultAction) }
        .onDisappear { signIn.cancel(); model.pendingDesktop = nil }
    }

    private func desktopDetail(_ a: Account) -> String {
        switch model.desktopSignIn(a) {
        case .matches: "Signed in as the same account as CLI."
        case .signedOut: "\(a.name) gets its own Claude, so both accounts stay signed in. Sign in to CLI first."
        case .belongsTo, .someoneElse: "Signed in as someone else. In Claude, sign out, then sign in as \(a.name)."
        case .unverified: "Signed in. Sign in to CLI to check it's the same account."
        }
    }
}

struct RemoveView: View {
    @Bindable var model: AppModel
    let account: Account
    let close: () -> Void
    @State private var signOut = false
    @State private var isWorking = false

    private var detail: String {
        switch (account.cliFolder, account.desktopFolder) {
        case (nil, nil): "It leaves this list. Claude on this Mac keeps its sign-in, settings and history."
        case (nil, _): "It leaves this list, and its Desktop data moves to the Trash. The CLI keeps its sign-in and history."
        case (_, nil): "It leaves this list and signs out of the CLI. Its CLI settings and history move to the Trash. Claude Desktop stays as it is."
        default: "It signs out of the CLI, and its settings, history and Desktop data on this Mac move to the Trash."
        }
    }

    var body: some View {
        Dialog(title: "Remove \(account.name)?", detail: detail + " Your Claude account itself isn't affected.") {
            if account.cliFolder == nil {
                Card { SwitchRow("Also sign out of the CLI", last: true, isOn: $signOut) }
            }
            if let text = model.problem { Problem(text: text) }
        } buttons: {
            Button("Cancel", action: close).buttonStyle(Pill(.soft)).keyboardShortcut(.cancelAction)
            Button(isWorking ? "Removing…" : "Remove") {
                isWorking = true
                Task {
                    await model.remove(account, signOutStandard: signOut)
                    isWorking = false
                    if model.problem == nil { close() }
                }
            }
            .buttonStyle(Pill(.danger)).disabled(isWorking)
        }
    }
}

struct UninstallView: View {
    @Bindable var model: AppModel
    let close: () -> Void
    @State private var result: AppModel.UninstallResult?
    @State private var isWorking = false

    var body: some View {
        if case .done(let appIsInTrash) = result {
            Dialog(title: "Claude Switcher is uninstalled",
                   detail: (appIsInTrash ? "" : "Move the Claude Switcher app to the Trash yourself. ")
                       + "Open a new terminal window before you use claude again.") { EmptyView() } buttons: {
                Button("Quit") { NSApp.terminate(nil) }.buttonStyle(Pill(.primary)).keyboardShortcut(.defaultAction)
            }
            .interactiveDismissDisabled()
        } else {
            Dialog(title: "Uninstall Claude Switcher?", detail: "Your Claude accounts themselves aren't affected.") {
                Card {
                    if let made = list(own: true) { Row("Signed out, and data moved to the Trash", detail: made) { EmptyView() } }
                    if let kept = list(own: false) { Row("Stays signed in, with its settings and history", detail: kept) { EmptyView() } }
                    if model.shellIsOn { Row("Terminal switching", detail: "Its lines are removed from ~/.zshrc.") { EmptyView() } }
                    Row("Claude Switcher and its settings", detail: "Moved to the Trash.", last: true) { EmptyView() }
                }
                switch result {
                case .blocked(let text): Problem(text: text)
                case .signOutFailed(let text): Problem(text: text + " If you uninstall anyway, its sign-in stays in your Keychain.")
                default: EmptyView()
                }
            } buttons: {
                Button("Cancel", action: close).buttonStyle(Pill(.soft)).keyboardShortcut(.cancelAction).disabled(isWorking)
                Button(isWorking ? "Uninstalling…" : canForce ? "Uninstall anyway" : "Uninstall") {
                    let force = canForce
                    isWorking = true
                    Task {
                        result = await model.uninstall(app: Bundle.main.bundleURL, evenIfSignedIn: force)
                        isWorking = false
                    }
                }
                .buttonStyle(Pill(.danger)).disabled(isWorking)
            }
            .interactiveDismissDisabled(isWorking)
        }
    }

    private var canForce: Bool { if case .signOutFailed = result { true } else { false } }

    /// For example "Personal (CLI and Desktop)". An account can have one side in Claude's own folders and one in this app's.
    private func list(own: Bool) -> String? {
        let parts = model.state.accounts.compactMap { a -> String? in
            let sides = [(a.cliFolder != nil) == own ? "CLI" : nil, (a.desktopFolder != nil) == own ? "Desktop" : nil].compactMap { $0 }
            return sides.isEmpty ? nil : "\(a.name) (\(sides.joined(separator: " and ")))"
        }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }
}
