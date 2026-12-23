import AppKit
import Carbon.HIToolbox
import ServiceManagement
import SwitcherCore
import UserNotifications

enum Notifier {
    static var isAvailable: Bool { Bundle.main.bundleIdentifier != nil }

    static func requestPermission() {
        guard isAvailable else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    static func post(_ event: UsageEvent, account: Account) {
        guard isAvailable else { return }
        let c = UNMutableNotificationContent()
        switch event {
        case .reached(let percent, let limit):
            c.title = "\(account.name) has used \(percent)% of its \(limit) limit"
            c.body = "You can switch accounts from the menu bar."
        case .reset(let limit):
            c.title = "\(account.name)'s \(limit) limit has reset"
        }
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil))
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

enum LoginItem {
    static var isOn: Bool { SMAppService.mainApp.status == .enabled }
    static func set(_ on: Bool) throws { on ? try SMAppService.mainApp.register() : try SMAppService.mainApp.unregister() }
}

extension HotKeyChoice {
    var label: String {
        switch self {
        case .off: "Off"
        case .controlOptionC: "⌃⌥C"
        case .controlOptionSpace: "⌃⌥Space"
        case .optionCommandU: "⌥⌘U"
        }
    }
    fileprivate var code: (key: Int, modifiers: Int)? {
        switch self {
        case .off: nil
        case .controlOptionC: (kVK_ANSI_C, controlKey | optionKey)
        case .controlOptionSpace: (kVK_Space, controlKey | optionKey)
        case .optionCommandU: (kVK_ANSI_U, optionKey | cmdKey)
        }
    }
}

@MainActor
final class HotKey {
    static var action: () -> Void = {}
    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?

    func set(_ choice: HotKeyChoice) {
        if let ref { UnregisterEventHotKey(ref) }
        ref = nil
        guard let code = choice.code else { return }
        if handler == nil {
            var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
                DispatchQueue.main.async { MainActor.assumeIsolated { HotKey.action() } }
                return noErr
            }, 1, &type, nil, &handler)
        }
        RegisterEventHotKey(UInt32(code.key), UInt32(code.modifiers), EventHotKeyID(signature: 0x43535754, id: 1),
                            GetApplicationEventTarget(), 0, &ref)
    }
}
