import AppKit
import SwitcherCore

@MainActor
struct DesktopController {
    static let bundleID = "com.anthropic.claudefordesktop"
    let paths: Paths

    private func running(_ state: AppState) -> [(id: String, app: NSRunningApplication)] {
        NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleID).compactMap { app in
            guard let args = DesktopProfile.arguments(of: app.processIdentifier),
                  let id = DesktopProfile.accountID(arguments: args, state: state, paths: paths) else { return nil }
            return (id, app)
        }
    }

    func openAccounts(_ state: AppState) -> Set<String> { Set(running(state).map(\.id)) }

    func bringForward(_ account: Account, _ state: AppState) {
        running(state).first { $0.id == account.id }?.app.activate()
    }

    /// Asks Claude to quit, as Cmd-Q does. It is never forced, so Claude can still protect unsaved work.
    func quitAll(_ state: AppState) async throws {
        let apps = running(state).map(\.app)
        for app in apps { app.terminate() }
        for _ in 0..<100 where apps.contains(where: { !$0.isTerminated }) {
            try await Task.sleep(for: .milliseconds(200))
        }
        if apps.contains(where: { !$0.isTerminated }) {
            throw ToolError("Claude didn't quit, so nothing was switched. Check it for an open question, then try again.")
        }
    }

    func open(_ account: Account) async throws {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.bundleID) else {
            throw ToolError("Claude Desktop isn't installed.")
        }
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        config.arguments = DesktopProfile.arguments(account, paths)
        config.environment = DesktopProfile.environment(account, paths)
        _ = try await NSWorkspace.shared.openApplication(at: url, configuration: config)
    }
}
