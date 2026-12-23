import Foundation

public enum Theme: String, Codable, CaseIterable, Sendable { case system, light, dark }

public enum UpdateMode: String, Codable, CaseIterable, Sendable {
    /// Install new versions, tell the person about them, or only look when asked.
    case automatic, notify, manual
}

public struct Shortcut: Codable, Equatable, Sendable {
    /// The virtual key code, and the modifiers in the form macOS uses for global shortcuts.
    public var keyCode: Int
    public var modifiers: Int
    /// What is printed on the key, for showing it later.
    public var key: String
    public init(keyCode: Int, modifiers: Int, key: String) { self.keyCode = keyCode; self.modifiers = modifiers; self.key = key }

    public static let command = 0x100, shift = 0x200, option = 0x800, control = 0x1000
    static let functionKeys: Set<Int> = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113, 106, 64, 79, 80, 90]

    public var label: String {
        [(Self.control, "⌃"), (Self.option, "⌥"), (Self.shift, "⇧"), (Self.command, "⌘")]
            .filter { modifiers & $0.0 != 0 }.map(\.1).joined() + key
    }

    /// A plain letter would be taken away from every app, so one of these keys has to be held.
    public var isUsable: Bool { modifiers & (Self.command | Self.option | Self.control) != 0 || Self.functionKeys.contains(keyCode) }
}

public enum ShortcutAction: String, Codable, CaseIterable, Sendable {
    case openMenu, nextCLI, nextDesktop, refresh
}

public struct AlertSettings: Codable, Equatable, Sendable {
    public var firstOn = true
    /// Also the level at which the toolbar and menu turn orange.
    public var first = 80
    public var secondOn = true
    public var second = 95
    public var onReset = true
    public var fiveHour = true
    public var sevenDay = true
    public var sound = true
    /// A file in ~/Library/Sounds. nil is the sound macOS uses for notifications.
    public var soundFile: String?
    /// Accounts that stay quiet.
    public var muted: Set<String> = []
    public init() {}

    private enum Old: String, CodingKey { case at80, at95 }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self), old = try decoder.container(keyedBy: Old.self)
        firstOn = try c.decodeIfPresent(Bool.self, forKey: .firstOn) ?? old.decodeIfPresent(Bool.self, forKey: .at80) ?? true
        first = try c.decodeIfPresent(Int.self, forKey: .first) ?? 80
        secondOn = try c.decodeIfPresent(Bool.self, forKey: .secondOn) ?? old.decodeIfPresent(Bool.self, forKey: .at95) ?? true
        second = try c.decodeIfPresent(Int.self, forKey: .second) ?? 95
        onReset = try c.decodeIfPresent(Bool.self, forKey: .onReset) ?? true
        fiveHour = try c.decodeIfPresent(Bool.self, forKey: .fiveHour) ?? true
        sevenDay = try c.decodeIfPresent(Bool.self, forKey: .sevenDay) ?? true
        sound = try c.decodeIfPresent(Bool.self, forKey: .sound) ?? true
        soundFile = try c.decodeIfPresent(String.self, forKey: .soundFile)
        muted = try c.decodeIfPresent(Set<String>.self, forKey: .muted) ?? []
    }
}

/// The one choice of shortcut that older versions saved.
enum OldHotKey: String, Codable {
    case off, controlOptionC, controlOptionSpace, optionCommandU
    var shortcut: Shortcut? {
        switch self {
        case .off: nil
        case .controlOptionC: Shortcut(keyCode: 8, modifiers: Shortcut.control | Shortcut.option, key: "C")
        case .controlOptionSpace: Shortcut(keyCode: 49, modifiers: Shortcut.control | Shortcut.option, key: "Space")
        case .optionCommandU: Shortcut(keyCode: 32, modifiers: Shortcut.option | Shortcut.command, key: "U")
        }
    }
}
