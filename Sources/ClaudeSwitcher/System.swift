import AppKit
import Carbon.HIToolbox
import ServiceManagement
import SwitcherCore
import UserNotifications

/// Notifications from this app. Clicking one opens the menu.
@MainActor
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    enum Permission { case unknown, notAsked, allowed, denied, refusedByMac }
    static let shared = Notifier()
    var onClick: () -> Void = {}

    /// A program outside an app bundle has no notifications, and asking for them would crash it.
    private var center: UNUserNotificationCenter? {
        guard Bundle.main.bundleIdentifier != nil, Bundle.main.bundleURL.pathExtension == "app" else { return nil }
        #if DEBUG
        // Test copies must not ask the person at this Mac for permission.
        if Bundle.main.bundleIdentifier!.hasSuffix("check") { return nil }
        #endif
        let c = UNUserNotificationCenter.current()
        c.delegate = self
        return c
    }

    #if DEBUG
    /// Stands in for macOS in test copies.
    var testAnswer: Permission?
    var testSent: [String] = []
    #endif

    func start() { _ = center }

    func permission() async -> Permission {
        #if DEBUG
        if let testAnswer { return testAnswer }
        #endif
        guard let center else { return .unknown }
        return switch await center.notificationSettings().authorizationStatus {
        case .notDetermined: .notAsked
        case .denied: .denied
        default: .allowed
        }
    }

    /// Shows the macOS question the first time. After that macOS answers by itself.
    @discardableResult
    func ask() async -> Permission {
        do { _ = try await center?.requestAuthorization(options: [.alert, .sound]) } catch {
            // macOS doesn't even ask for an app that is outside the Applications folder.
            if await permission() == .notAsked { return .refusedByMac }
        }
        return await permission()
    }

    func post(_ event: UsageEvent, account: Account, _ settings: AlertSettings) {
        switch event {
        case .reached(let percent, let limit):
            send("\(account.name) has used \(percent)% of its \(limit) limit", "You can switch accounts from the menu bar.", settings)
        case .reset(let limit): send("\(account.name)'s \(limit) limit has reset", "", settings)
        }
    }

    func send(_ title: String, _ body: String, _ settings: AlertSettings, done: @escaping @Sendable (Error?) -> Void = { _ in }) {
        let c = UNMutableNotificationContent()
        c.title = title
        c.body = body
        if settings.sound {
            let file = settings.soundFile.flatMap { FileManager.default.fileExists(atPath: AlertSound.folder(Paths()).appending(path: $0).path) ? $0 : nil }
            c.sound = file.map { UNNotificationSound(named: UNNotificationSoundName($0)) } ?? .default
        }
        #if DEBUG
        if testAnswer != nil { testSent.append(title) }
        #endif
        center?.add(UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil), withCompletionHandler: done)
    }

    static func openSettings() {
        let id = Bundle.main.bundleIdentifier ?? ""
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(id)")!)
    }

    /// Without this, macOS hides a notification while one of this app's windows is in front.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent n: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive r: UNNotificationResponse) async {
        await MainActor.run { Notifier.shared.onClick() }
    }
}

/// The notification sound. macOS plays only files in a Sounds folder, so the chosen one is copied to ~/Library/Sounds.
enum AlertSound {
    private static let prefix = "Claude Switcher - "
    static let included = URL(filePath: "/System/Library/Sounds")

    static func folder(_ paths: Paths) -> URL { paths.home.appending(path: "Library/Sounds") }
    static func title(_ file: String) -> String { String(file.dropFirst(prefix.count)).replacing(/\.[^.]*$/, with: "") }

    /// The sounds that come with macOS.
    static let all: [URL] = ((try? FileManager.default.contentsOfDirectory(at: included, includingPropertiesForKeys: nil)) ?? [])
        .filter { $0.pathExtension == "aiff" }.sorted { $0.lastPathComponent < $1.lastPathComponent }

    static func add(_ source: URL, to paths: Paths) async throws -> String {
        guard let sound = NSSound(contentsOf: source, byReference: true), sound.duration > 0 else { throw ToolError("macOS can't play that file. Choose another one.") }
        guard sound.duration <= 30 else { throw ToolError("Choose a sound of 30 seconds or less. macOS doesn't play longer ones.") }
        let fm = FileManager.default, name = prefix + source.deletingPathExtension().lastPathComponent + ".caf"
        try fm.createDirectory(at: folder(paths), withIntermediateDirectories: true)
        let temp = fm.temporaryDirectory.appending(path: "\(UUID().uuidString).caf")
        defer { try? fm.removeItem(at: temp) }
        // Notifications can't play MP3 or M4A, so every sound is saved in a form they can.
        let out = try await Command.run(URL(filePath: "/usr/bin/afconvert"), ["-f", "caff", "-d", "LEI16", source.path, temp.path],
                                        environment: ["PATH": "/usr/bin:/bin"], directory: fm.temporaryDirectory, timeout: 30)
        guard out.code == 0 else { throw ToolError("That sound couldn't be prepared. Choose another one.") }
        try Data(contentsOf: temp).write(to: folder(paths).appending(path: name), options: .atomic)
        return name
    }

    /// Removes the copies this app made, and nothing else in the folder.
    static func clean(_ paths: Paths, except kept: String?) {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder(paths), includingPropertiesForKeys: nil)) ?? []
        for f in files where f.lastPathComponent.hasPrefix(prefix) && f.lastPathComponent != kept { try? FileManager.default.removeItem(at: f) }
    }

    @MainActor private static var playing: NSSound?
    @MainActor static func play(_ file: String, _ paths: Paths) {
        #if DEBUG
        if Bundle.main.bundleIdentifier?.hasSuffix("check") == true { return }
        #endif
        playing?.stop()
        playing = NSSound(contentsOf: folder(paths).appending(path: file), byReference: true)
        playing?.play()
    }
}

enum InstalledBrowsers {
    /// Every app that opens web links, except helpers tucked inside other apps.
    @MainActor static func list() -> [(id: String, name: String)] {
        var seen = Set<String>()
        return NSWorkspace.shared.urlsForApplications(toOpen: URL(string: "https://example.com")!).compactMap { url in
            guard let id = Bundle(url: url)?.bundleIdentifier, !url.deletingLastPathComponent().path.contains(".app/"),
                  url.path.hasPrefix("/Applications/") || url.path.hasPrefix("/System/")
                    || url.deletingLastPathComponent().path == NSHomeDirectory() + "/Applications",
                  seen.insert(id).inserted else { return nil }
            return (id, FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: ""))
        }
    }
}

/// Opening at login. macOS ties its own login item to the first copy of an app that asked, and refuses every other copy,
/// even after that one is deleted. For that case there is a launch agent, a small file macOS reads at login.
enum LoginItem {
    enum State { case off, on, needsApproval }

    static var agentFile: URL? {
        Bundle.main.bundleIdentifier.map {
            FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/LaunchAgents/\($0).login.plist")
        }
    }
    private static var hasAgent: Bool { agentFile.map { FileManager.default.fileExists(atPath: $0.path) } ?? false }

    static var state: State {
        let status = hasAgent ? SMAppService.statusForLegacyPlist(at: agentFile!) : SMAppService.mainApp.status
        if status == .requiresApproval { return .needsApproval }
        return hasAgent || status == .enabled ? .on : .off
    }

    static func set(_ on: Bool, app: URL = Bundle.main.bundleURL) throws {
        guard on else {
            if hasAgent, let file = agentFile { try FileManager.default.removeItem(at: file) }
            if [.enabled, .requiresApproval].contains(SMAppService.mainApp.status) { try SMAppService.mainApp.unregister() }
            return
        }
        guard app.pathExtension == "app", !app.path.hasPrefix("/Volumes/"), !app.path.contains("/AppTranslocation/") else {
            throw ToolError("Move Claude Switcher to the Applications folder first, then open it from there.")
        }
        do { try SMAppService.mainApp.register() } catch {
            // When the person said no in System Settings, that answer stands.
            if SMAppService.mainApp.status == .requiresApproval { return }
            try writeAgent(app)
        }
    }

    private static func writeAgent(_ app: URL) throws {
        guard let file = agentFile, let id = Bundle.main.bundleIdentifier else { return }
        let agent: [String: Any] = [
            "Label": "\(id).login", "ProgramArguments": ["/usr/bin/open", app.path], "RunAtLoad": true,
            "LimitLoadToSessionType": "Aqua", "AssociatedBundleIdentifiers": [id],
        ]
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: agent, format: .xml, options: 0).write(to: file, options: .atomic)
    }

    /// The app may have been moved since the file was written.
    static func refresh() {
        if hasAgent, Bundle.main.bundleURL.path.hasPrefix("/Applications/") { try? writeAgent(Bundle.main.bundleURL) }
    }

    static func openSettings() { SMAppService.openSystemSettingsLoginItems() }
}

/// Shortcuts that work in every app.
@MainActor
final class HotKeys {
    static var action: (ShortcutAction) -> Void = { _ in }
    private var refs: [EventHotKeyRef] = []
    private var handler: EventHandlerRef?

    /// Returns the ones macOS refused, because another app has them.
    func set(_ shortcuts: [String: Shortcut]) -> Set<ShortcutAction> {
        refs.forEach { UnregisterEventHotKey($0) }
        refs = []
        if handler == nil, !shortcuts.isEmpty {
            var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
                var id = EventHotKeyID()
                GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                                  MemoryLayout<EventHotKeyID>.size, nil, &id)
                let index = Int(id.id)
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        if ShortcutAction.allCases.indices.contains(index) { HotKeys.action(ShortcutAction.allCases[index]) }
                    }
                }
                return noErr
            }, 1, &type, nil, &handler)
        }
        var refused: Set<ShortcutAction> = []
        for (i, action) in ShortcutAction.allCases.enumerated() {
            guard let s = shortcuts[action.rawValue] else { continue }
            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(UInt32(s.keyCode), UInt32(s.modifiers), EventHotKeyID(signature: 0x43535754, id: UInt32(i)),
                                             GetApplicationEventTarget(), 0, &ref)
            if status == noErr, let ref { refs.append(ref) } else { refused.insert(action) }
        }
        return refused
    }
}

extension Shortcut {
    init?(_ e: NSEvent) {
        let f = e.modifierFlags
        var m = 0
        if f.contains(.command) { m |= Self.command }
        if f.contains(.option) { m |= Self.option }
        if f.contains(.control) { m |= Self.control }
        if f.contains(.shift) { m |= Self.shift }
        let named: [Int: String] = [
            kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦",
            kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
            kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
            kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10",
            kVK_F11: "F11", kVK_F12: "F12", kVK_F13: "F13", kVK_F14: "F14", kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17", kVK_F18: "F18", kVK_F19: "F19", kVK_F20: "F20",
        ]
        guard let key = named[Int(e.keyCode)] ?? e.characters(byApplyingModifiers: [])?.uppercased(), !key.isEmpty else { return nil }
        self.init(keyCode: Int(e.keyCode), modifiers: m, key: key)
    }
}

extension Theme {
    var appearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}
