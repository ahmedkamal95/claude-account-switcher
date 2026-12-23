import AppKit
import SwiftUI
import SwitcherCore

/// Draws the SwiftUI label but lets clicks through to the status bar button under it.
private final class PassThroughHostingView: NSHostingView<AnyView> {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate, NSWindowDelegate {
    var model: AppModel!
    var item: NSStatusItem!
    private var label: PassThroughHostingView!
    let popover = NSPopover()
    var settings: NSWindow?
    let route = SettingsRoute()
    private let hotKey = HotKey()
    private var isFirstRun = false

    func applicationDidFinishLaunching(_ note: Notification) {
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--snapshots"), args.indices.contains(i + 1) {
            Snapshots.write(to: URL(filePath: args[i + 1]))
            NSApp.terminate(nil)
            return
        }
        #if DEBUG
        if let i = args.firstIndex(of: "--check-uninstall"), args.indices.contains(i + 1) {
            Task { await SelfCheck.uninstall(self, home: URL(filePath: args[i + 1])) }
            return
        }
        if args.contains("--check-links") { Task { await SelfCheck.links(self) }; return }
        if args.contains("--status") { SelfCheck.printStatus(); exit(0) }
        #endif
        installMenu()
        Task {
            #if DEBUG
            if args.contains("--check") {
                model = SelfCheck.model()
                begin()
                await SelfCheck.run(self)
                return
            }
            #endif
            if args.contains("--demo") { model = Demo.model() } else {
                guard let loaded = await loadModel() else { return }
                model = loaded
            }
            begin()
        }
    }

    private func loadModel() async -> AppModel? {
        let paths = Paths()
        do {
            if let state = try Store(paths: paths).load() { return AppModel(paths: paths, state: state) }
        } catch {
            // Starting fresh would lose track of the account folders, so stop instead.
            let alert = NSAlert()
            alert.messageText = "Claude Switcher can't read its accounts file"
            alert.informativeText = "\(paths.stateFile.path)\n\n\(error.localizedDescription)"
            alert.addButton(withTitle: "Quit")
            NSApp.activate()
            alert.runModal()
            NSApp.terminate(nil)
            return nil
        }
        isFirstRun = true
        return AppModel(paths: paths, state: AppState())
    }

    private func begin() {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.autosaveName = "ClaudeSwitcher"
        label = PassThroughHostingView(rootView: AnyView(EmptyView()))
        if let button = item.button {
            button.addSubview(label)
            button.target = self
            button.action = #selector(clicked)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        popover.behavior = .transient
        popover.delegate = self
        let host = NSHostingController(rootView: PopoverView(model: model) { [weak self] in self?.showSettings($0) })
        host.sizingOptions = .preferredContentSize
        popover.contentViewController = host
        HotKey.action = { [weak self] in self?.togglePopover() }
        model.onHotKeyChange = { [weak self] in self?.hotKey.set($0) }
        hotKey.set(model.state.hotKey)
        if !model.isDemo { Notifier.requestPermission() }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in await self?.model.refresh() }
        }
        drawLabel()
        model.start()
        // A menu bar app is easy to miss, so a new install opens its window.
        if isFirstRun { showSettings(.accounts) }
    }

    private func drawLabel() {
        withObservationTracking {
            label.rootView = AnyView(ToolbarLabel(state: model.state, usage: model.usage, now: model.now))
        } onChange: { [weak self] in
            Task { @MainActor in self?.drawLabel() }
        }
        let size = label.fittingSize
        item.length = size.width + 12
        let height = item.button?.bounds.height ?? NSStatusBar.system.thickness
        label.frame = NSRect(x: 6, y: (height - size.height) / 2, width: size.width, height: size.height)
        item.button?.setAccessibilityLabel("Claude Switcher")
    }

    @objc private func clicked() {
        if NSApp.currentEvent?.type == .rightMouseUp { showMenu() } else { togglePopover() }
    }

    func togglePopover() {
        if popover.isShown { popover.performClose(nil); return }
        guard let button = item.button else { return }
        model.tick()
        model.message = nil
        model.pendingDesktop = nil
        NSApp.activate()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    private func showMenu() {
        let menu = NSMenu()
        menu.addItem(.sectionHeader(title: "CLI account"))
        for account in model.state.accounts {
            let i = menu.addItem(withTitle: account.name, action: #selector(pickCLI(_:)), keyEquivalent: "")
            i.representedObject = account.id
            i.state = model.isActive(account, .cli) ? .on : .off
            i.target = self
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Settings…", action: #selector(menuSettings), keyEquivalent: ",").target = self
        menu.addItem(withTitle: "Quit Claude Switcher", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = menu
        item.button?.performClick(nil)
        item.menu = nil
    }

    @objc private func pickCLI(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? String, let a = model.state.account(id) { model.choose(a, .cli) }
    }
    @objc private func menuSettings() { showSettings(.accounts) }

    func showSettings(_ page: SettingsPage) {
        popover.performClose(nil)
        model.reloadChoices()
        model.problem = nil
        route.page = page == .addAccount ? .accounts : page
        if settings == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 660),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
            w.title = "Claude Switcher Settings"
            w.titleVisibility = .hidden
            w.titlebarAppearsTransparent = true
            w.isMovableByWindowBackground = true
            w.isReleasedWhenClosed = false
            w.contentViewController = NSHostingController(rootView: SettingsView(model: model, route: route))
            w.setContentSize(NSSize(width: 900, height: 660))
            w.center()
            settings = w
        }
        NSApp.activate()
        settings?.makeKeyAndOrderFront(nil)
        // Otherwise the first name field is selected, and a stray key would rename an account.
        DispatchQueue.main.async { [settings] in settings?.makeFirstResponder(nil) }
        if page == .addAccount { route.sheet = .add }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if model != nil { showSettings(.accounts) }
        return false
    }

    /// A menu bar app shows no main menu, but copy, paste and Cmd-W in its windows still come from one.
    private func installMenu() {
        let main = NSMenu(), app = NSMenu(), edit = NSMenu(title: "Edit"), window = NSMenu(title: "Window")
        app.addItem(withTitle: "Quit Claude Switcher", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        window.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        for sub in [app, edit, window] {
            let i = NSMenuItem()
            i.submenu = sub
            main.addItem(i)
        }
        NSApp.mainMenu = main
    }
}
