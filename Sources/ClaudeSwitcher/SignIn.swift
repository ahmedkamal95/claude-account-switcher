import Foundation
import Observation
import SwitcherCore

/// Runs one of Claude Code's own sign-in commands. The app only passes its link along; Claude Code finishes the sign-in itself.
@MainActor @Observable
final class SignIn {
    enum Target: Equatable { case claude, mcp(String) }
    enum Phase: Equatable { case idle, starting, waiting(URL), done, failed(String) }
    private(set) var phase = Phase.idle
    @ObservationIgnored private var process: Process?
    @ObservationIgnored private var input: Pipe?

    func start(_ account: Account, _ target: Target = .claude, model: AppModel) {
        cancel()
        guard !model.isDemo else { phase = .waiting(URL(string: "https://claude.com/sign-in")!); return }
        #if DEBUG
        if let test = ProcessInfo.processInfo.environment["CHECK_LINK"].flatMap(URL.init) { phase = .waiting(test); return }
        #endif
        guard let exe = model.cli.executable else { phase = .failed("Claude Code isn't installed."); return }
        let linkFile = model.paths.root.appending(path: "link-\(UUID().uuidString)")
        let p = Process()
        switch target {
        case .claude:
            p.executableURL = exe
            // Filling in the known email helps when the browser is signed in to another account.
            p.arguments = ["auth", "login", "--claudeai"] + (account.email.map { ["--email", $0] } ?? [])
        case .mcp(let name):
            // This command insists on a terminal, so `script` gives it one.
            p.executableURL = URL(filePath: "/usr/bin/script")
            p.arguments = ["-q", "/dev/null", exe.path, "mcp", "login", name]
        }
        p.currentDirectoryURL = model.paths.workDir
        p.environment = model.cli.environment(for: account).merging([
            "BROWSER": model.paths.linkCatcher.path, "CLAUDE_SWITCHER_LINK_FILE": linkFile.path,
        ]) { $1 }
        let pipe = Pipe()
        p.standardInput = pipe
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { phase = .failed(error.localizedDescription); return }
        process = p
        input = pipe
        phase = .starting
        Task {
            defer { try? FileManager.default.removeItem(at: linkFile) }
            let deadline = Date().addingTimeInterval(600)
            while p.isRunning, process === p {
                if phase == .starting, let text = try? String(contentsOf: linkFile, encoding: .utf8),
                   let url = URL(string: text), url.scheme == "https" {
                    phase = .waiting(url)
                }
                if Date() > deadline { p.terminate() }
                try? await Task.sleep(for: .milliseconds(300))
            }
            guard process === p else { return }
            process = nil
            if target == .claude {
                await model.refresh(account)
                model.tick()
                if model.cliStatus[account.id]?.loggedIn == true { model.useMatchingDesktop(for: account) }
                phase = model.cliStatus[account.id]?.loggedIn == true ? .done : .failed("Sign-in didn't finish. Try again.")
            } else {
                phase = p.terminationStatus == 0 && p.terminationReason == .exit ? .done : .failed("Sign-in didn't finish. Try again.")
            }
        }
    }

    func cancel() {
        let p = process
        process = nil
        input = nil
        if p?.isRunning == true { p?.terminate() }
        phase = .idle
    }
}
