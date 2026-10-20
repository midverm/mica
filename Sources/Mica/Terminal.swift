import AppKit
import SwiftTerm
import Darwin

@MainActor
final class ShellView: LocalProcessTerminalView {
    var onFocus: (() -> Void)?
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        sender.draggingPasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) ? .copy : []
    }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty else { return false }
        pasteText(urls.map { shellQuote($0.path) }.joined(separator: " "))
        return true
    }
}

func shellQuote(_ path: String) -> String { "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'" }

@MainActor
final class TerminalPane: FlippedView, LocalProcessTerminalViewDelegate {
    let id = UUID()
    private var terminalStorage: ShellView?
    private var appliedScrollback: Int?
    private var renderingVisible = false
    var isTerminalLoaded: Bool { terminalStorage != nil }
    // Restored tabs need only their folder and name until the user opens them.
    var terminal: ShellView {
        if let terminalStorage { return terminalStorage }
        var options = TerminalOptions()
        options.scrollback = max(100, min(100_000, Settings.defaults.integer(forKey: "scrollback")))
        options.cursorStyle = .steadyBlock
        let view = ShellView(frame: NSRect(x: 0, y: 0, width: 700, height: 500), font: Settings.font, options: options)
        terminalStorage = view
        appliedScrollback = options.scrollback
        view.processDelegate = self
        view.caretViewTracksFocus = true
        view.suspendsRenderingWhenNotVisible = true
        view.onFocus = { [weak self] in self?.focused?() }
        view.registerForDraggedTypes([.fileURL])
        addSubview(view)
        applySettings()
        layoutTerminal()
        return view
    }
    var directory: String
    var title = ""
    var exited = false
    var started = false
    var stopped = false
    var exitCode: Int32?
    var changed: (() -> Void)?
    var focused: (() -> Void)?
    var didExit: (() -> Void)?
    private var exitLabel: NSTextField?
    private var restartButton: NSButton?

    init(directory: String) {
        self.directory = validDirectory(directory)
        super.init(frame: .zero)
        wantsLayer = true
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        layoutTerminal()
    }
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        layoutTerminal()
    }
    private func layoutTerminal() {
        let footer: CGFloat = exited ? 38 : 0
        terminalStorage?.frame = NSRect(x: 18, y: 14, width: max(40, bounds.width - 30), height: max(30, bounds.height - 24 - footer))
        exitLabel?.frame = NSRect(x: 20, y: bounds.height - 31, width: max(80, bounds.width - 170), height: 20)
        restartButton?.frame = NSRect(x: bounds.width - 136, y: bounds.height - 35, width: 120, height: 28)
    }
    func applySettings() {
        guard let terminal = terminalStorage else { return }
        layer?.backgroundColor = NSColor.clear.cgColor
        let font = Settings.font
        if terminal.font != font { terminal.font = font }
        terminal.optionAsMetaKey = Settings.defaults.bool(forKey: "optionMeta")
        terminal.optionAsMetaKeyForFunctionalKeys = true
        // Completion warnings may emit BEL; keep them from flashing the screen.
        terminal.bellStyle = .none
        terminal.nativeForegroundColor = Palette.ink
        terminal.nativeBackgroundColor = Palette.surface.withAlphaComponent(0)
        terminal.caretColor = Palette.accent
        terminal.selectedTextBackgroundColor = Palette.accent.withAlphaComponent(0.22)
        terminal.selectedTextForegroundColor = Palette.ink
        terminal.installColors(Palette.ansi)
        let scrollback = max(100, min(100_000, Settings.defaults.integer(forKey: "scrollback")))
        if scrollback != appliedScrollback {
            terminal.changeScrollback(scrollback)
            appliedScrollback = scrollback
        }
        // Prefer the per-row glyph cache; only damaged rows are rebuilt.
        terminal.metalBufferingMode = .perRowPersistent
        updateRenderer()
    }
    func setRenderingVisible(_ visible: Bool) {
        guard renderingVisible != visible else { return }
        renderingVisible = visible
        updateRenderer()
    }
    private func updateRenderer() {
        guard let terminal = terminalStorage, started, !stopped else { return }
        do { try terminal.setUseMetal(renderingVisible && Settings.defaults.bool(forKey: "gpu")) }
        catch { NSLog("Mica: could not update Metal renderer: %@", error.localizedDescription) }
    }
    func start() {
        guard !started else { return }
        let terminal = self.terminal
        started = true; stopped = false; exited = false
        applySettings()
        exitLabel?.isHidden = true; restartButton?.isHidden = true
        needsLayout = true
        var environment = ProcessInfo.processInfo.environment
        for key in ["XPC_SERVICE_NAME", "XPC_FLAGS", "TERM_SESSION_ID", "SWIFTTERM_METAL", "MICA_SMOKE_OUTPUT"] { environment.removeValue(forKey: key) }
        environment["TERM"] = "xterm-256color"
        environment["COLORTERM"] = "truecolor"
        environment["TERM_PROGRAM"] = "Mica"
        environment["TERM_PROGRAM_VERSION"] = "1.0.5"
        environment["TERM_SESSION_ID"] = id.uuidString
        environment["SHELL"] = Settings.shell
        if environment["LANG"] == nil { environment["LANG"] = "en_US.UTF-8" }
        let executable = isSmokeTest ? "/bin/zsh" : Settings.shell
        guard FileManager.default.isExecutableFile(atPath: executable) else {
            exited = true; showExit("Shell is not executable. Choose a shell in Settings."); return
        }
        terminal.startProcess(executable: executable, args: isSmokeTest ? ["-f"] : ["-l"],
                              environment: environment.map { "\($0.key)=\($0.value)" }, currentDirectory: directory)
    }
    @objc func restart() {
        guard exited else { return }
        terminal.feed(text: "\u{1b}c")
        started = false; title = ""; start()
        window?.makeFirstResponder(terminal)
        changed?()
    }
    var hasJobs: Bool {
        guard started, !exited, let process = terminalStorage?.process, process.running else { return false }
        let group = tcgetpgrp(process.childfd)
        return (group > 0 && group != process.shellPid) || !childProcesses(process.shellPid).isEmpty
    }
    func refreshDirectory() {
        guard started, !exited, let path = processDirectory(terminal.process.shellPid), path != directory else { return }
        directory = path; changed?()
    }
    func stop() {
        guard !stopped else { return }; stopped = true
        guard let terminal = terminalStorage else { return }
        terminal.processDelegate = nil
        if let process = terminal.process, process.running {
            let group = tcgetpgrp(process.childfd)
            if group > 0 && group != getpgrp() { kill(-group, SIGHUP) }
            process.terminate()
        }
        // updateUiClosed stops the render loop; release the view to escalate child teardown.
        _ = terminal.updateUiClosed()
    }
    func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) { changed?() }
    func setTerminalTitle(source: LocalProcessTerminalView, title: String) { self.title = String(title.prefix(240)); changed?() }
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {
        guard let directory, let url = URL(string: directory), url.isFileURL,
              url.host == nil || url.host == "" || url.host == "localhost" || url.host == Host.current().localizedName else { return }
        self.directory = validDirectory(url.path); changed?()
    }
    func processTerminated(source: TerminalView, exitCode: Int32?) {
        guard !stopped else { return }
        exited = true; self.exitCode = exitCode
        showExit(exitCode.map { "Shell exited · status \($0)" } ?? "Shell ended")
        changed?(); didExit?()
    }
    func processFailedToStart(source: TerminalView, error: LocalProcessError) {
        exited = true; showExit("Could not start shell: \(error)"); changed?()
    }
    private func showExit(_ message: String) {
        if exitLabel == nil {
            let caption = label(size: 12)
            caption.textColor = .secondaryLabelColor
            addSubview(caption); exitLabel = caption
            let button = NSButton(title: "Restart shell", target: self, action: #selector(restart))
            button.bezelStyle = .rounded
            addSubview(button); restartButton = button
        }
        exitLabel?.stringValue = message; exitLabel?.isHidden = false; restartButton?.isHidden = false; needsLayout = true
    }
}

@MainActor
final class TerminalSession {
    let id = UUID()
    var customName: String?
    var panes: [TerminalPane]
    var activePane: TerminalPane
    var root: NSView
    var zoomed = false
    init(directory: String, name: String? = nil) {
        let pane = TerminalPane(directory: directory)
        activePane = pane; panes = [pane]; root = pane; customName = name
    }
    var name: String {
        if let customName, !customName.isEmpty { return customName }
        let path = activePane.directory
        return path == FileManager.default.homeDirectoryForCurrentUser.path ? "Terminal" : URL(fileURLWithPath: path).lastPathComponent
    }
    func split(vertical: Bool) -> TerminalPane {
        let old = activePane
        let new = TerminalPane(directory: old.directory)
        let parent = old.superview as? NSSplitView
        let index = parent?.arrangedSubviews.firstIndex(of: old) ?? 0
        old.removeFromSuperview()
        let split = NSSplitView(frame: old.frame)
        split.isVertical = vertical; split.dividerStyle = .thin
        let half = vertical ? split.bounds.width / 2 : split.bounds.height / 2
        old.frame = NSRect(x: 0, y: 0, width: vertical ? half : split.bounds.width, height: vertical ? split.bounds.height : half)
        new.frame = old.frame
        split.addArrangedSubview(old); split.addArrangedSubview(new)
        if let parent { parent.insertArrangedSubview(split, at: index) } else { root = split }
        panes.append(new); activePane = new
        split.adjustSubviews()
        split.setPosition(half, ofDividerAt: 0)
        return new
    }
    func removeActivePane() {
        let old = activePane
        guard panes.count > 1, let split = old.superview as? NSSplitView,
              let survivor = split.arrangedSubviews.first(where: { $0 !== old }) else { return }
        let parent = split.superview as? NSSplitView
        let index = parent?.arrangedSubviews.firstIndex(of: split) ?? 0
        survivor.removeFromSuperview(); old.removeFromSuperview(); split.removeFromSuperview()
        if let parent { parent.insertArrangedSubview(survivor, at: index) } else { root = survivor }
        panes.removeAll { $0 === old }; old.stop(); activePane = panes.last!
    }
    func stop() { panes.forEach { $0.stop() } }
}
