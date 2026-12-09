import AppKit

@main
@MainActor
enum MicaMain {
    static func main() {
        Settings.register()
        let application = NSApplication.shared
        let delegate = AppDelegate()
        application.delegate = delegate
        application.setActivationPolicy(.regular)
        application.run()
        withExtendedLifetime(delegate) {}
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    var windows: [TerminalWindow] = []
    private var preferences: PreferencesWindow?
    private var shortcuts: NSWindowController?
    private var keyMonitor: Any?
    private var bypassUpdateCloseConfirm = false
    var active: TerminalWindow? { windows.first { $0.window === NSApp.keyWindow } }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.appearance = Settings.appearance
        createMenus()
        if !isSmokeTest, Settings.defaults.bool(forKey: "restore"),
           let data = Settings.defaults.data(forKey: "windows"),
           let saved = try? JSONDecoder().decode([[SavedWorkspace]].self, from: data), !saved.isEmpty {
            saved.prefix(8).forEach { createWindow(saved: $0) }
        } else { createWindow() }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let active = self.active else { return event }
            let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
            if event.keyCode == 48 && (flags == [.control] || flags == [.control, .shift]) {
                flags.contains(.shift) ? active.previousSession() : active.nextSession(); return nil
            }
            return event
        }
        NSApp.activate(ignoringOtherApps: true)
        if isMemoryTest { MemoryTest.run(app: self) }
        else if isSmokeTest { SmokeTest.run(app: self) }
    }
    @objc func newWindow() { createWindow(); save() }
    func createWindow(saved: [SavedWorkspace]? = nil) {
        let controller = TerminalWindow(saved: saved)
        windows.append(controller)
        controller.onChange = { [weak self] in self?.save() }
        controller.onClosed = { [weak self, weak controller] in
            self?.windows.removeAll { $0 === controller }; self?.save()
        }
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
        controller.focusTerminal()
    }
    func save() {
        guard !isSmokeTest else { return }
        if let data = try? JSONEncoder().encode(windows.map(\.snapshot)) { Settings.defaults.set(data, forKey: "windows") }
    }
    func applySettings() {
        NSApp.appearance = Settings.appearance
        windows.forEach { $0.applySettings() }
    }
    @objc func showSettings() {
        if preferences == nil { preferences = PreferencesWindow { [weak self] in self?.applySettings() } }
        preferences?.showWindow(nil); preferences?.window?.makeKeyAndOrderFront(nil)
    }
    @objc func checkForUpdates() {
        showSettings()
        AppUpdater.shared.checkForUpdates()
    }
    func prepareForUpdateRelaunch() -> Bool {
        let panes = windows.flatMap { $0.sessions.flatMap(\.panes) }
        if let first = windows.first, !first.confirmClose(panes: panes) { return false }
        bypassUpdateCloseConfirm = true
        save()
        return true
    }
    @objc func closeActive() {
        if let active { active.closePane() } else { NSApp.keyWindow?.performClose(nil) }
    }
    @objc func about() {
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: "Mica", .applicationVersion: "1.1.0",
            .version: "Native macOS terminal",
            .credits: NSAttributedString(string: "A quiet place for the command line.\n\nTerminal engine: SwiftTerm\nMiguel de Icaza and contributors · MIT license")
        ])
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { newWindow() }; return true
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if bypassUpdateCloseConfirm { return .terminateNow }
        let panes = windows.flatMap { $0.sessions.flatMap(\.panes) }
        if let first = windows.first, !first.confirmClose(panes: panes) { return .terminateCancel }
        save(); return .terminateNow
    }
    func applicationWillTerminate(_ notification: Notification) {
        windows.forEach { $0.sessions.forEach { $0.stop() } }
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
    }

    private func createMenus() {
        let main = NSMenu()
        func submenu(_ title: String) -> NSMenu {
            let root = main.addItem(withTitle: title, action: nil, keyEquivalent: "")
            let menu = NSMenu(title: title); root.submenu = menu; return menu
        }
        @discardableResult
        func item(_ menu: NSMenu, _ title: String, _ action: Selector, _ key: String = "",
                  _ modifiers: NSEvent.ModifierFlags = [.command], target: AnyObject? = nil) -> NSMenuItem {
            let entry = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
            entry.keyEquivalentModifierMask = modifiers; entry.target = target; return entry
        }
        let app = submenu("Mica")
        item(app, "About Mica", #selector(about), target: self)
        item(app, "Check for Updates…", #selector(checkForUpdates), target: self)
        app.addItem(.separator())
        item(app, "Settings…", #selector(showSettings), ",", target: self)
        app.addItem(.separator())
        let services = NSMenu(title: "Services"); let servicesItem = app.addItem(withTitle: "Services", action: nil, keyEquivalent: "")
        servicesItem.submenu = services; NSApp.servicesMenu = services
        app.addItem(.separator())
        item(app, "Hide Mica", #selector(NSApplication.hide(_:)), "h")
        item(app, "Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option])
        item(app, "Show All", #selector(NSApplication.unhideAllApplications(_:)))
        app.addItem(.separator()); item(app, "Quit Mica", #selector(NSApplication.terminate(_:)), "q")

        let shell = submenu("Shell")
        item(shell, "New Window", #selector(newWindow), "n", target: self)
        item(shell, "New Session", #selector(TerminalWindow.newSession), "t")
        item(shell, "Open Workspace…", #selector(TerminalWindow.openWorkspace), "o")
        shell.addItem(.separator())
        item(shell, "Split Right", #selector(TerminalWindow.splitRight), "d")
        item(shell, "Split Down", #selector(TerminalWindow.splitDown), "d", [.command, .shift])
        item(shell, "Focus Pane", #selector(TerminalWindow.togglePaneZoom), "\r", [.command, .shift])
        shell.addItem(.separator())
        item(shell, "Export Text…", #selector(TerminalWindow.exportBuffer), "s", [.command, .shift])
        item(shell, "Show Working Folder in Finder", #selector(TerminalWindow.revealDirectory))
        item(shell, "Copy Working Directory", #selector(TerminalWindow.copyDirectory))
        shell.addItem(.separator())
        item(shell, "Close Pane or Session", #selector(closeActive), "w", target: self)
        item(shell, "Close Window", #selector(NSWindow.performClose(_:)), "w", [.command, .shift])

        let edit = submenu("Edit")
        item(edit, "Undo", Selector(("undo:")), "z")
        item(edit, "Redo", Selector(("redo:")), "z", [.command, .shift])
        edit.addItem(.separator())
        item(edit, "Cut", #selector(NSText.cut(_:)), "x")
        item(edit, "Copy", #selector(NSText.copy(_:)), "c")
        item(edit, "Paste", #selector(NSText.paste(_:)), "v")
        item(edit, "Select All", #selector(NSText.selectAll(_:)), "a")
        edit.addItem(.separator())
        item(edit, "Find…", #selector(TerminalWindow.find), "f")
        item(edit, "Find Next", #selector(TerminalWindow.findNext), "g")
        item(edit, "Find Previous", #selector(TerminalWindow.findPrevious), "g", [.command, .shift])
        item(edit, "Clear Screen and Scrollback", #selector(TerminalWindow.clearBuffer), "k")
        item(edit, "Reset Terminal", #selector(TerminalWindow.resetTerminal))

        let view = submenu("View")
        item(view, "Toggle Sidebar", #selector(TerminalWindow.toggleSidebar), "b")
        view.addItem(.separator())
        item(view, "Increase Font Size", #selector(TerminalWindow.zoomIn), "+")
        item(view, "Increase Font Size", #selector(TerminalWindow.zoomIn), "=").isHidden = true
        item(view, "Decrease Font Size", #selector(TerminalWindow.zoomOut), "-")
        item(view, "Reset Font Size", #selector(TerminalWindow.zoomReset), "0")
        view.addItem(.separator())
        item(view, "Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control])

        let navigate = submenu("Navigate")
        item(navigate, "Next Session", #selector(TerminalWindow.nextSession), "]", [.command, .shift])
        item(navigate, "Previous Session", #selector(TerminalWindow.previousSession), "[", [.command, .shift])
        item(navigate, "Next Pane", #selector(TerminalWindow.nextPane), "]")
        item(navigate, "Previous Pane", #selector(TerminalWindow.previousPane), "[")
        navigate.addItem(.separator())
        for number in 1...9 {
            item(navigate, number == 9 ? "Last Session" : "Session \(number)", #selector(TerminalWindow.selectSession(_:)), String(number)).tag = number
        }

        let window = submenu("Window")
        item(window, "Minimize", #selector(NSWindow.performMiniaturize(_:)), "m")
        item(window, "Zoom", #selector(NSWindow.performZoom(_:)))
        window.addItem(.separator()); item(window, "Bring All to Front", #selector(NSApplication.arrangeInFront(_:)))
        NSApp.windowsMenu = window
        let help = submenu("Help")
        item(help, "Keyboard Shortcuts", #selector(showShortcuts), "?", target: self)
        NSApp.helpMenu = help; NSApp.mainMenu = main
    }

    @objc func showShortcuts() {
        if let shortcuts { shortcuts.showWindow(nil); shortcuts.window?.makeKeyAndOrderFront(nil); return }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 550, height: 620), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Keyboard Shortcuts"; window.center(); window.isReleasedWhenClosed = false
        let scroll = NSScrollView(frame: window.contentView!.bounds); scroll.autoresizingMask = [.width, .height]
        scroll.hasVerticalScroller = true
        let text = NSTextView(frame: NSRect(x: 0, y: 0, width: 530, height: 780))
        text.isEditable = false; text.textContainerInset = NSSize(width: 26, height: 24)
        text.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        text.string = """
        Mica shortcuts

        ⌘ N             New window
        ⌘ T             New session
        ⌘ O             Open a workspace folder
        ⌘ W             Close pane or session
        ⇧ ⌘ W           Close window
        ⌘ 1 … 8         Select session
        ⌘ 9             Last session
        ⇧ ⌘ [ / ]       Previous / next session
        ⌃ Tab           Next session (⇧ to reverse)

        ⌘ D             Split right
        ⇧ ⌘ D           Split down
        ⌘ [ / ]         Previous / next pane
        ⇧ ⌘ Return      Focus / restore active pane
        ⌘ B             Toggle sidebar

        ⌘ C / V         Copy selection / paste
        ⌘ A             Select all output
        ⌘ F             Find in output
        ⌘ G / ⇧ ⌘ G     Next / previous match
        Escape          Close find
        ⌘ K             Clear screen and scrollback
        ⌘ + / − / 0     Font size / reset
        ⇧ ⌘ S           Export terminal text
        ⌘ ,             Settings
        ⌃ ⌘ F           Full screen

        Familiar shell controls

        ⌃ C             Interrupt foreground job
        ⌃ D             End input / exit shell
        ⌃ Z             Suspend foreground job
        ⌃ L             Redraw screen
        ⌃ A / E         Beginning / end of line
        ⌃ U / K / W     Delete line / suffix / word
        ⌃ R             Search shell history
        ⌥ ← / →         Previous / next word
        Tab             Shell completion
        ↑ / ↓           Shell history

        Shell bindings depend on your shell and config.
        Option as Meta can be disabled in Settings for
        international keyboard input.

        Hold Shift to select text when an application
        captures the mouse. Command-click opens links.
        Drop files into a terminal to paste quoted paths.
        Right-click a session or workspace to manage it.
        """
        scroll.documentView = text; window.contentView?.addSubview(scroll)
        let controller = NSWindowController(window: window); shortcuts = controller
        controller.showWindow(nil)
    }
}
