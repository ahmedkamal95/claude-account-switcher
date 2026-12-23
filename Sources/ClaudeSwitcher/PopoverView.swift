import SwiftUI
import SwitcherCore

struct PopoverView: View {
    @Bindable var model: AppModel
    var openSettings: (SettingsPage) -> Void = { _ in }

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Text("Claude accounts").font(.system(size: 16, weight: .semibold))
                Spacer()
                Button { Task { await model.refresh() } } label: {
                    HStack(spacing: 5) {
                        Text(updated)
                        if model.isRefreshing { ProgressView().controlSize(.mini) } else { Image(systemName: "arrow.clockwise") }
                    }
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                }
                .buttonStyle(.plain).help("Refresh usage now")
            }
            cards
            if let account = model.pendingDesktop { confirm(account) }
            if let release = model.updater.release {
                notice("Version \(release.version) is available", model.updater.isBusy ? "Updating…" : "The app restarts after updating.", "Update") {
                    Task { await model.updater.install() }
                }
                .disabled(model.updater.isBusy)
            }
            if !model.shellIsOn && !model.state.accounts.isEmpty {
                notice("Terminal switching is off", "Turn it on so CLI follows your choice.", "Turn on") { openSettings(.cli) }
            }
            if let text = model.problem {
                Label(text, systemImage: "exclamationmark.triangle.fill").font(.system(size: 12)).foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else if model.isSwitchingDesktop {
                Text("Switching Desktop…").font(.system(size: 12)).foregroundStyle(.secondary)
            } else if let text = model.message {
                Text(text).font(.system(size: 12)).foregroundStyle(.secondary)
            }
            Divider()
            HStack(spacing: 18) {
                if !model.state.accounts.isEmpty { footer("Add account", "plus") { openSettings(.addAccount) } }
                Spacer()
                footer("Settings", "gearshape") { openSettings(.accounts) }
                footer("Quit", "power") { NSApp.terminate(nil) }
            }
        }
        .padding(16)
        .frame(width: 400)
    }

    @ViewBuilder private var cards: some View {
        if model.state.accounts.isEmpty {
            Welcome(model: model) { openSettings(.addAccount) }
        }
        let list = VStack(spacing: 12) {
            ForEach(model.state.accounts) { AccountCard(model: model, account: $0) { openSettings(.accounts) } }
        }
        // Three cards fit on a small laptop screen; more scroll.
        if model.state.accounts.count > 3 { ScrollView { list }.frame(height: 560) } else { list }
    }

    private var updated: String {
        guard let d = model.lastUpdated else { return "Not updated yet" }
        let m = Int(model.now.timeIntervalSince(d) / 60)
        return m < 1 ? "Updated just now" : "Updated \(m) min ago"
    }

    private func confirm(_ account: Account) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Switch Desktop to \(account.name)?").font(.system(size: 14, weight: .medium))
            Text(model.switchDetail(account))
                .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button { model.pendingDesktop = nil } label: { Text("Cancel").frame(maxWidth: .infinity) }
                    .keyboardShortcut(.cancelAction)
                Button { model.confirmDesktop() } label: { Text("Switch").frame(maxWidth: .infinity) }
                    .buttonStyle(Pill(.primary))
            }
            .buttonStyle(Pill(.soft)).padding(.top, 8)
        }
        .padding(14).background(RoundedRectangle(cornerRadius: 14).fill(Color.primary.opacity(0.06)))
    }

    private func notice(_ title: String, _ detail: String, _ button: String, action: @escaping () -> Void) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .medium))
                Text(detail).font(.system(size: 12)).foregroundStyle(.secondary)
            }
            Spacer()
            Button(button, action: action).buttonStyle(Pill(.soft))
        }
        .padding(12).background(RoundedRectangle(cornerRadius: 12).fill(Color.orange.opacity(0.12)))
    }

    private func footer(_ title: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Label(title, systemImage: icon).font(.system(size: 13)) }
            .buttonStyle(.plain).contentShape(Rectangle())
    }
}

struct AccountCard: View {
    @Bindable var model: AppModel
    let account: Account
    let signIn: () -> Void
    private var usage: Usage? { model.usage[account.id] }
    private var almostFull: Bool { max(usage?.fiveHour?.percent ?? 0, usage?.sevenDay?.percent ?? 0) >= model.state.alerts.first }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Avatar(account: account)
                VStack(alignment: .leading, spacing: 1) {
                    Text(account.name).font(.system(size: 14, weight: .semibold))
                    Text(account.email ?? "Not signed in yet").font(.system(size: 12)).foregroundStyle(.secondary)
                        .truncationMode(.middle)
                }
                .lineLimit(1)
                Spacer(minLength: 0)
                if almostFull {
                    Text("Almost full").font(.system(size: 12, weight: .medium)).foregroundStyle(Color.warningText)
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(Capsule().fill(Color.orange.opacity(0.15)))
                }
            }
            if model.cliStatus[account.id]?.loggedIn == false {
                HStack {
                    Text("Sign in to CLI to see usage").font(.system(size: 13)).foregroundStyle(.secondary)
                    Spacer()
                    Button("Sign in", action: signIn).buttonStyle(Pill(.primary))
                }
            } else {
                HStack(spacing: 10) { gauge("5 hours", usage?.fiveHour); gauge("7 days", usage?.sevenDay) }
                if let error = model.usageErrors[account.id] {
                    Text(error).font(.system(size: 12)).foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 10) { tile(.desktop, "desktopcomputer"); tile(.cli, "terminal") }
            MixUpNotice(model: model, account: account)
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color.primary.opacity(0.03)))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.primary.opacity(0.12)))
    }

    private func gauge(_ title: String, _ w: UsageWindow?) -> some View {
        HStack(spacing: 8) {
            Ring(fraction: Double(w?.percent ?? 0) / 100, color: (w?.percent ?? 0) >= model.state.alerts.first ? .orange : account.color.solid)
                .frame(width: 50, height: 50)
                .overlay {
                    Text(w.map { "\($0.percent)%" } ?? "–").font(.system(size: 13, weight: .semibold).monospacedDigit())
                }
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 13, weight: .medium))
                Text(resetText(w)).font(.system(size: 12)).foregroundStyle(.secondary).minimumScaleFactor(0.85)
            }
            .lineLimit(1)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .help(w?.resetsAt.map { "Resets in \(ResetText.timeLeft($0, now: model.now))" } ?? "")
    }

    private func resetText(_ w: UsageWindow?) -> String {
        guard let w else { return "Unavailable" }
        return w.resetsAt.map { "Resets \(ResetText.clock($0, now: model.now))" } ?? "No reset time"
    }

    private func tile(_ surface: Surface, _ icon: String) -> some View {
        let on = model.isActive(account, surface)
        let closed = surface == .desktop && !model.openDesktops.contains(account.id)
        let signedOut = surface == .desktop ? model.desktopSignIn(account) == .signedOut : model.cliStatus[account.id]?.loggedIn == false
        let status = signedOut ? "Signed out" : !on ? (closed || surface == .cli ? "Switch" : "Open") : closed ? "Not open" : "Active"
        return Button { model.choose(account, surface) } label: {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.system(size: 16)).frame(width: 20)
                    .foregroundStyle(on ? Color.brand : .secondary)
                VStack(alignment: .leading, spacing: 1) {
                    Text(surface.title).font(.system(size: 13, weight: .semibold))
                    Text(status).font(.system(size: 12)).foregroundStyle(on ? Color.brand : .secondary)
                }
                .lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: on ? "checkmark" : "chevron.right").font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(on ? Color.brand : .secondary)
            }
            .padding(.horizontal, 12).frame(height: 52).contentShape(Rectangle())
            .background(RoundedRectangle(cornerRadius: 10).fill(on ? Color.brand.opacity(0.12) : Color.primary.opacity(0.04)))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(on ? Color.brand.opacity(0.35) : Color.primary.opacity(0.10)))
        }
        .buttonStyle(.plain)
        .disabled(model.isSwitchingDesktop && surface == .desktop)
        .accessibilityLabel("\(account.name), \(surface.title)")
        .accessibilityValue(status)
    }
}

/// Shown when Desktop is signed in as someone other than the card says.
struct MixUpNotice: View {
    let model: AppModel
    let account: Account
    /// In a list, the other account's card already offers the same fix.
    var isAlone = false
    var body: some View {
        switch model.desktopSignIn(account) {
        case .belongsTo(let id):
            if let owner = model.state.account(id) {
                box("This Desktop is signed in as \(owner.name).") {
                    Button("Fix") { model.giveDesktop(of: account, to: owner) }.buttonStyle(Pill(.soft))
                }
            }
        case .someoneElse: box("Desktop is signed in to a different Claude account than CLI.") { EmptyView() }
        case .signedOut, .matches, .unverified:
            if let c = model.claimableDesktop(account), isAlone || !c.verified {
                box(c.verified ? "Claude for \(c.owner.name) is really signed in as \(account.name)."
                               : "The Claude listed under \(c.owner.name) is signed in as someone else. Is that \(account.name)?") {
                    Button(c.verified ? "Fix" : "Yes, use it") { model.giveDesktop(of: c.owner, to: account) }.buttonStyle(Pill(.soft))
                }
            } else if let twin = model.twin(account) { box("CLI is signed in to the same Claude account as \(twin.name).") { EmptyView() } }
        }
    }

    private func box(_ text: String, @ViewBuilder action: () -> some View) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.warningText)
            Text(text).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            action()
        }
        .padding(10).background(RoundedRectangle(cornerRadius: 10).fill(Color.orange.opacity(0.13)))
    }
}

/// What a new install shows: nothing is added until the person chooses.
struct Welcome: View {
    let model: AppModel
    let addOther: () -> Void
    @State private var isAdding = false

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "person.crop.circle.badge.plus").font(.system(size: 34)).foregroundStyle(Color.brand).accessibilityHidden(true)
            VStack(spacing: 4) {
                Text("Add your first account").font(.system(size: 16, weight: .semibold))
                Text("Using the Claude on this Mac keeps its sign-in, settings and history.")
                    .font(.system(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(spacing: 8) {
                Button {
                    isAdding = true
                    Task { await model.addThisMac(); isAdding = false }
                } label: { Text(isAdding ? "Adding…" : "Use the Claude on this Mac").frame(maxWidth: .infinity) }
                    .buttonStyle(Pill(.primary)).disabled(isAdding)
                Button(action: addOther) { Text("Add a different account").frame(maxWidth: .infinity) }.buttonStyle(Pill(.soft))
            }
            .frame(width: 250)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 28).padding(.horizontal, 16)
    }
}
