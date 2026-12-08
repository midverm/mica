import AppKit
import SwiftTerm
import Darwin

@MainActor
final class ShellView: LocalProcessTerminalView {
    var onFocus: (() -> Void)?
    var onScreenChange: (() -> Void)?

    override func rangeChanged(source: TerminalView, startY: Int, endY: Int) {
        onScreenChange?()
    }
    override func mouseDown(with event: NSEvent) {
        if let window, window.firstResponder !== self { window.makeFirstResponder(self) }
        super.mouseDown(with: event)
    }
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

private let localHostName = Host.current().localizedName

@MainActor
final class TerminalPane: FlippedView, LocalProcessTerminalViewDelegate {
    let id = UUID()
    private var terminalStorage: ShellView?
    private var appliedScrollback: Int?
    private var lastAppliedDark: Bool?
    private var renderingVisible = false
    private var hasIndependentSurface = false
    private(set) var fullscreenBackground: NSColor?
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
        view.notifyUpdateChanges = true
        view.onScreenChange = { [weak self] in self?.refreshFullscreenBackground() }
        view.registerForDraggedTypes([.fileURL])
        addSubview(view)
        applySettings()
        layoutTerminal()
        return view
    }
    var directory: String
    var cachedDirectoryForSymbol = ""
    var cachedDirectorySymbol = "folder"
    var title = ""
    private(set) var workingAgentLogos: Set<String> = []
    var exited = false
    var started = false
    var stopped = false
    var exitCode: Int32?
    var changed: (() -> Void)?
    var focused: (() -> Void)?
    var didExit: (() -> Void)?
    var surfaceChanged: (() -> Void)?
    private var exitLabel: NSTextField?
    private var restartButton: NSButton?

    init(directory: String) {
        self.directory = validDirectory(directory)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerCurve = .continuous
    }
    required init?(coder: NSCoder) { fatalError() }

    override func mouseDown(with event: NSEvent) {
        if let terminal = terminalStorage, window?.firstResponder !== terminal {
            window?.makeFirstResponder(terminal)
        }
    }

    override func layout() {
        super.layout()
        layoutTerminal()
    }
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        layoutTerminal()
    }
    private func layoutTerminal() {
        let footer: CGFloat = exited ? 42 : 0
        terminalStorage?.frame = NSRect(x: 18, y: 14, width: max(40, bounds.width - 30), height: max(30, bounds.height - 24 - footer))
        let buttonWidth = min(132, max(0, bounds.width - 24))
        let buttonX = bounds.width - buttonWidth - 12
        exitLabel?.frame = NSRect(x: 18, y: bounds.height - 33, width: max(0, buttonX - 26), height: 20)
        restartButton?.frame = NSRect(x: max(0, buttonX), y: bounds.height - 38, width: buttonWidth, height: 30)
    }
    func setIndependentSurface(_ enabled: Bool) {
        guard hasIndependentSurface != enabled else { return }
        hasIndependentSurface = enabled
        layer?.cornerRadius = enabled ? 14 : 0
        layer?.masksToBounds = enabled
        layer?.borderWidth = enabled ? 0.5 : 0
        updateSurfaceColors()
    }
    private func updateSurfaceColors() {
        layer?.backgroundColor = hasIndependentSurface ? (fullscreenBackground ?? Palette.terminalSurface).cgColor : nil
        layer?.borderColor = hasIndependentSurface ? Palette.terminalOutline.cgColor : nil
    }
    private func refreshFullscreenBackground() {
        let color = exited ? nil : terminalStorage?.fullscreenBackgroundColor(defaultBackground: Palette.surface)
        guard fullscreenBackground != color else { return }
        fullscreenBackground = color
        updateSurfaceColors()
        surfaceChanged?()
    }
    func applySettings() {
        guard let terminal = terminalStorage else { return }
        let optionMeta = Settings.defaults.bool(forKey: "optionMeta")
        if terminal.optionAsMetaKey != optionMeta {
            terminal.optionAsMetaKey = optionMeta
        }
        terminal.optionAsMetaKeyForFunctionalKeys = true
        // Completion warnings may emit BEL; keep them from flashing the screen.
        terminal.bellStyle = .none
        let font = Settings.font
        if terminal.font != font { terminal.font = font }
        let isDark = Palette.dark
        if lastAppliedDark != isDark {
            lastAppliedDark = isDark
            updateSurfaceColors()
            terminal.nativeForegroundColor = Palette.ink
            terminal.nativeBackgroundColor = Palette.surface.withAlphaComponent(0)
            terminal.caretColor = Palette.accent
            terminal.selectedTextBackgroundColor = Palette.accent.withAlphaComponent(0.22)
            terminal.selectedTextForegroundColor = Palette.ink
            terminal.minimumContrastRatio = isDark ? 1.0 : 4.5
            terminal.fontSmoothing = isDark
            terminal.installColors(Palette.ansi)
        }
        let scrollback = max(100, min(100_000, Settings.defaults.integer(forKey: "scrollback")))
        if scrollback != appliedScrollback {
            terminal.changeScrollback(scrollback)
            appliedScrollback = scrollback
        }
        // Prefer the per-row glyph cache; only damaged rows are rebuilt.
        if terminal.metalBufferingMode != .perRowPersistent {
            terminal.metalBufferingMode = .perRowPersistent
        }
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
        workingAgentLogos.removeAll()
        applySettings()
        exitLabel?.isHidden = true; restartButton?.isHidden = true
        needsLayout = true
        var environment = ProcessInfo.processInfo.environment
        for key in ["XPC_SERVICE_NAME", "XPC_FLAGS", "TERM_SESSION_ID", "SWIFTTERM_METAL", "MICA_SMOKE_OUTPUT"] { environment.removeValue(forKey: key) }
        environment["TERM"] = "xterm-256color"
        environment["COLORTERM"] = "truecolor"
        environment["TERM_PROGRAM"] = "Mica"
        environment["TERM_PROGRAM_VERSION"] = "1.0.6"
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
    var activeProcessName: String? {
        guard started, !exited, let process = terminalStorage?.process, process.running else { return nil }
        return foregroundProcessName(for: process.shellPid, childFD: process.childfd)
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
    func programStatusChanged(source: TerminalView, records: [TerminalProgramStatus]) {
        guard started, !stopped, !exited else { return }
        let working = Set(records.compactMap { record -> String? in
            guard record.state == .working, let app = record.effectiveApp else { return nil }
            return agentLogo(for: app.lowercased())
        })
        guard workingAgentLogos != working else { return }
        workingAgentLogos = working
        changed?()
    }
    func setTerminalTitle(source: LocalProcessTerminalView, title: String) {
        let next = String(title.prefix(240))
        guard self.title != next else { return }
        self.title = next
        changed?()
    }
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {
        guard let directory, let url = URL(string: directory), url.isFileURL,
              url.host == nil || url.host == "" || url.host == "localhost" || url.host == localHostName else { return }
        let next = validDirectory(url.path)
        guard next != self.directory else { return }
        self.directory = next
        changed?()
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
        refreshFullscreenBackground()
        if exitLabel == nil {
            let caption = label(size: 12)
            caption.textColor = .secondaryLabelColor
            addSubview(caption); exitLabel = caption
            let button = glassButton("arrow.clockwise", title: "Restart shell", help: "Restart shell", circle: false, target: self, action: #selector(restart))
            addSubview(button); restartButton = button
        }
        exitLabel?.stringValue = message; exitLabel?.isHidden = false; restartButton?.isHidden = false; needsLayout = true
    }
}

@MainActor
private final class PaneSplitView: NSSplitView, NSSplitViewDelegate {
    override var dividerThickness: CGFloat { 8 }
    override func drawDivider(in rect: NSRect) {}

    init(frame: NSRect, vertical: Bool) {
        super.init(frame: frame)
        isVertical = vertical
        dividerStyle = .thin
        delegate = self
    }
    required init?(coder: NSCoder) { fatalError() }

    private var availableLength: CGFloat {
        max(0, (isVertical ? bounds.width : bounds.height) - dividerThickness)
    }
    private var minimumPaneLength: CGFloat {
        min(isVertical ? 144 : 92, floor(availableLength / 2))
    }
    func splitView(_ splitView: NSSplitView, constrainMinCoordinate proposedMinimumPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat {
        max(proposedMinimumPosition, minimumPaneLength)
    }
    func splitView(_ splitView: NSSplitView, constrainMaxCoordinate proposedMaximumPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat {
        min(proposedMaximumPosition, availableLength - minimumPaneLength)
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
        return path == userHomePath ? "Terminal" : URL(fileURLWithPath: path).lastPathComponent
    }
    func split(vertical: Bool) -> TerminalPane {
        let old = activePane
        let new = TerminalPane(directory: old.directory)
        let parent = old.superview as? NSSplitView
        let index = parent?.arrangedSubviews.firstIndex(of: old) ?? 0
        let split = PaneSplitView(frame: old.frame, vertical: vertical)
        old.removeFromSuperview()
        let length = vertical ? split.bounds.width : split.bounds.height
        let half = floor(max(0, length - split.dividerThickness) / 2)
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
        let frame = split.frame
        survivor.removeFromSuperview(); old.removeFromSuperview(); split.removeFromSuperview()
        survivor.frame = frame
        if let parent { parent.insertArrangedSubview(survivor, at: index) } else { root = survivor }
        panes.removeAll { $0 === old }; old.stop(); activePane = panes.last!
    }
    func stop() { panes.forEach { $0.stop() } }
}
