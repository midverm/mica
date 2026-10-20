import AppKit
import SwiftTerm

private enum SidebarRow {
    case group(Workspace)
    case session(Workspace, TerminalSession)
}

private let sessionDragType = NSPasteboard.PasteboardType("app.mica.terminal.session")

private enum ToolbarID {
    static let sidebar = NSToolbarItem.Identifier("sidebar")
    static let newSession = NSToolbarItem.Identifier("newSession")
    static let session = NSToolbarItem.Identifier("session")
    static let find = NSToolbarItem.Identifier("find")
    static let split = NSToolbarItem.Identifier("split")
}

private final class SessionRowView: NSTableCellView {
    let icon = NSImageView(image: NSImage(systemSymbolName: "terminal", accessibilityDescription: nil)!)
    let nameLabel = label(size: 13)
    override init(frame: NSRect) {
        super.init(frame: frame)
        identifier = .init("session")
        icon.contentTintColor = .secondaryLabelColor
        addSubview(icon); addSubview(nameLabel)
        imageView = icon; textField = nameLabel
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layout() {
        super.layout()
        icon.frame = NSRect(x: 12, y: 12, width: 14, height: 14)
        nameLabel.frame = NSRect(x: 36, y: 9, width: bounds.width - 48, height: 20)
    }
}

private final class SelectionRow: NSTableRowView {
    // The custom selection is translucent, so keep template icons in their
    // normal tint instead of AppKit's emphasized (white) selection style.
    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }
    override func drawSelection(in dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 2), xRadius: 8, yRadius: 8)
        (Palette.dark ? NSColor.white.withAlphaComponent(0.10) : NSColor.black.withAlphaComponent(0.055)).setFill()
        path.fill()
    }
}

@MainActor
final class TerminalWindow: NSWindowController, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate, NSToolbarDelegate {
    var workspaces: [Workspace] = []
    var selected: TerminalSession!
    private var rows: [SidebarRow] = []
    private let canvas = FlippedView()
    private let backdrop = NSVisualEffectView()
    private let sidebar = NSView()
    private let content = FlippedView()
    private let terminalHost = FlippedView()
    private let titleLabel = label(size: 14, weight: .semibold)
    private let directoryLabel = label(size: 12)
    private let statusLabel = label(size: 11)
    private let table = NSTableView()
    private let scroll = NSScrollView()
    private let sidebarToggle: NSButton
    private let newButton: NSButton
    private let folderButton: NSButton
    private let settingsButton: NSButton
    private let searchButton: NSButton
    private let splitButton: NSButton
    private var sidebarVisible = true
    private var timer: Timer?
    private var allowClose = false
    private var updatingSidebar = false
    private weak var displayedSession: TerminalSession?
    var onChange: (() -> Void)?
    var onClosed: (() -> Void)?

    init(saved: [SavedWorkspace]? = nil) {
        sidebarToggle = symbolButton("sidebar.left", help: "Toggle sidebar (⌘B)", target: nil, action: #selector(toggleSidebar))
        newButton = symbolButton("plus", help: "New session (⌘T)", target: nil, action: #selector(newSession))
        folderButton = symbolButton("folder.badge.plus", help: "Open workspace (⌘O)", target: nil, action: #selector(openWorkspace))
        settingsButton = symbolButton("gearshape", help: "Settings (⌘,)", target: nil, action: #selector(openSettings))
        searchButton = symbolButton("magnifyingglass", help: "Find (⌘F)", target: nil, action: #selector(find))
        splitButton = symbolButton("rectangle.split.2x1", help: "Split right (⌘D)", target: nil, action: #selector(splitRight))
        let window = TerminalNSWindow(contentRect: NSRect(x: 0, y: 0, width: 960, height: 640),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        super.init(window: window)
        window.delegate = self
        window.title = "Mica"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.toolbarStyle = .unified
        window.backgroundColor = .clear
        window.isOpaque = false
        window.isMovableByWindowBackground = false
        window.minSize = NSSize(width: 700, height: 430)
        window.tabbingMode = .disallowed
        if !isSmokeTest { window.setFrameAutosaveName("MicaWindowCompact") }
        window.isReleasedWhenClosed = false
        window.contentView = canvas
        window.center()
        buildInterface()
        if let saved, !saved.isEmpty {
            for item in saved.prefix(32) {
                let workspace = Workspace(name: item.name, directory: item.directory)
                for session in item.sessions.prefix(64) {
                    let tab = TerminalSession(directory: session.directory, name: session.name)
                    workspace.sessions.append(tab); wire(tab)
                }
                workspaces.append(workspace)
            }
            if sessions.isEmpty {
                let workspace = workspaces[0]
                let tab = TerminalSession(directory: workspace.directory)
                workspace.sessions.append(tab); wire(tab)
            }
        } else {
            let workspace = Workspace(name: "Personal", directory: FileManager.default.homeDirectoryForCurrentUser.path)
            let session = TerminalSession(directory: workspace.directory)
            workspace.sessions.append(session); workspaces = [workspace]; wire(session)
        }
        selected = sessions.first!
        reloadSidebar(); showSelected()
        applySettings()
    }
    required init?(coder: NSCoder) { fatalError() }
    var sessions: [TerminalSession] { workspaces.flatMap(\.sessions) }
    var isDirectoryPolling: Bool { timer?.isValid == true }
    var snapshot: [SavedWorkspace] { workspaces.map(\.saved) }
    var activePane: TerminalPane { selected.activePane }
    var sidebarSelectionMatchesSession: Bool {
        guard rows.indices.contains(table.selectedRow), case .session(_, let session) = rows[table.selectedRow] else { return false }
        return session === selected
    }

    private func buildInterface() {
        backdrop.material = .underWindowBackground; backdrop.blendingMode = .behindWindow; backdrop.state = .active
        canvas.addSubview(backdrop); canvas.addSubview(content); canvas.addSubview(sidebar)
        content.wantsLayer = true
        content.layer?.cornerRadius = 10
        content.layer?.cornerCurve = .continuous
        content.layer?.masksToBounds = true
        content.addSubview(terminalHost); content.addSubview(statusLabel)
        directoryLabel.textColor = .secondaryLabelColor
        statusLabel.textColor = .tertiaryLabelColor
        sidebar.addSubview(folderButton); sidebar.addSubview(settingsButton)
        folderButton.title = "New workspace"; folderButton.imagePosition = .imageLeading
        folderButton.font = .systemFont(ofSize: 11, weight: .medium)
        for button in [sidebarToggle, newButton, folderButton, settingsButton, searchButton, splitButton] { button.target = self }
        let toolbar = NSToolbar(identifier: "MicaToolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        toolbar.showsBaselineSeparator = false
        window?.toolbar = toolbar
        let column = NSTableColumn(identifier: .init("sessions"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column); table.headerView = nil
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.backgroundColor = .clear; table.selectionHighlightStyle = .regular
        table.intercellSpacing = NSSize(width: 0, height: 2)
        table.style = .plain; table.focusRingType = .none
        table.dataSource = self; table.delegate = self
        table.registerForDraggedTypes([sessionDragType])
        table.setDraggingSourceOperationMask(.move, forLocal: true)
        table.setDraggingSourceOperationMask([], forLocal: false)
        table.setAccessibilityLabel("Terminal sessions")
        let menu = NSMenu(); menu.delegate = self; table.menu = menu
        scroll.documentView = table; scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        sidebar.addSubview(scroll)
        canvas.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(layoutInterface), name: NSView.frameDidChangeNotification, object: canvas)
        canvas.onAppearanceChange = { [weak self] in self?.applyTheme() }
        layoutInterface()
    }

    @objc func layoutInterface() {
        let bounds = canvas.bounds
        let sidebarWidth: CGFloat = sidebarVisible ? 244 : 0
        let bodyTop = max(44, window.map { canvas.convert($0.contentLayoutRect, from: nil).minY } ?? 52)
        backdrop.frame = bounds
        sidebar.isHidden = !sidebarVisible
        sidebar.frame = NSRect(x: 0, y: bodyTop, width: 244, height: max(0, bounds.height - bodyTop))
        content.frame = NSRect(x: sidebarWidth + 6, y: bodyTop + 6, width: bounds.width - sidebarWidth - 14, height: max(40, bounds.height - bodyTop - 14))
        terminalHost.frame = NSRect(x: 0, y: 0, width: content.bounds.width, height: max(40, content.bounds.height - 28))
        statusLabel.frame = NSRect(x: 22, y: content.bounds.height - 24, width: content.bounds.width - 44, height: 16)
        // Sidebar uses AppKit's bottom-up coordinates.
        scroll.frame = NSRect(x: 12, y: 52, width: 220, height: max(0, sidebar.bounds.height - 64))
        table.tableColumns.first?.width = max(80, scroll.contentSize.width)
        folderButton.frame = NSRect(x: 20, y: 12, width: 124, height: 28)
        settingsButton.frame = NSRect(x: 200, y: 12, width: 28, height: 28)
        if let displayed = terminalHost.subviews.first { displayed.frame = terminalHost.bounds }
    }
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [ToolbarID.sidebar, ToolbarID.newSession, ToolbarID.session, ToolbarID.find, ToolbarID.split, .flexibleSpace]
    }
    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [ToolbarID.sidebar, ToolbarID.newSession, .flexibleSpace, ToolbarID.session, .flexibleSpace, ToolbarID.find, ToolbarID.split]
    }
    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        let item = NSToolbarItem(itemIdentifier: identifier)
        if identifier == ToolbarID.session {
            let title = NSStackView(views: [titleLabel, directoryLabel])
            title.orientation = .horizontal; title.alignment = .centerY; title.spacing = 12
            title.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                title.widthAnchor.constraint(greaterThanOrEqualToConstant: 140),
                title.widthAnchor.constraint(lessThanOrEqualToConstant: 440),
                title.heightAnchor.constraint(equalToConstant: 28)
            ])
            titleLabel.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
            item.view = title; item.label = "Session"; item.visibilityPriority = .high
        } else {
            let button: NSButton
            switch identifier {
            case ToolbarID.sidebar: button = sidebarToggle
            case ToolbarID.newSession: button = newButton
            case ToolbarID.find: button = searchButton
            case ToolbarID.split: button = splitButton
            default: return nil
            }
            button.frame = NSRect(x: 0, y: 0, width: 28, height: 28)
            item.view = button; item.label = button.toolTip ?? ""; item.toolTip = button.toolTip
        }
        item.isBordered = false
        return item
    }
    func windowDidResize(_ notification: Notification) { layoutInterface() }
    func windowDidBecomeKey(_ notification: Notification) { focusTerminal() }
    func windowDidChangeOcclusionState(_ notification: Notification) {
        guard selected != nil else { return }
        guard window?.occlusionState.contains(.visible) == true else {
            timer?.invalidate(); timer = nil
            return
        }
        guard timer == nil else { return }
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        timer?.tolerance = 0.7
    }

    private func wire(_ session: TerminalSession) {
        for pane in session.panes { wire(pane, session: session) }
    }
    private func wire(_ pane: TerminalPane, session: TerminalSession) {
        pane.focused = { [weak self, weak session, weak pane] in
            guard let self, let session, let pane else { return }
            session.activePane = pane
            self.updateHeader(); self.updatePaneFocus()
        }
        pane.changed = { [weak self, weak session] in
            guard let self, let session else { return }
            if self.selected === session { self.updateHeader() }
        }
    }
    private func reloadSidebar() {
        updatingSidebar = true
        rows = workspaces.flatMap { workspace in [SidebarRow.group(workspace)] + workspace.sessions.map { .session(workspace, $0) } }
        table.reloadData()
        updatingSidebar = false
        updateSidebarSelection()
    }
    private func updateSidebarSelection() {
        updatingSidebar = true
        defer { updatingSidebar = false }
        if let row = rows.firstIndex(where: { if case .session(_, let tab) = $0 { return tab === selected }; return false }) {
            table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
        let visible = table.rows(in: table.visibleRect)
        guard visible.location != NSNotFound else { return }
        for row in visible.location..<NSMaxRange(visible) where rows.indices.contains(row) {
            guard case .session(_, let session) = rows[row],
                  let cell = table.view(atColumn: 0, row: row, makeIfNecessary: false) as? SessionRowView else { continue }
            cell.nameLabel.font = .systemFont(ofSize: 13, weight: session === selected ? .medium : .regular)
        }
    }
    private func showSelected() {
        guard let selected else { return }
        let visiblePanes = selected.zoomed ? [selected.activePane] : selected.panes
        for pane in displayedSession?.panes ?? [] where !visiblePanes.contains(where: { $0 === pane }) {
            pane.setRenderingVisible(false)
        }
        terminalHost.subviews.forEach { $0.removeFromSuperview() }
        let view = selected.zoomed ? selected.activePane : selected.root
        view.removeFromSuperview()
        // NSSplitView opts its arranged children into Auto Layout. When a pane
        // becomes the manually sized root again, restore frame-based layout.
        view.translatesAutoresizingMaskIntoConstraints = true
        terminalHost.addSubview(view)
        view.frame = terminalHost.bounds
        view.autoresizingMask = [.width, .height]
        view.layoutSubtreeIfNeeded()
        selected.activePane.refreshDirectory()
        for pane in selected.panes {
            pane.setRenderingVisible(visiblePanes.contains { $0 === pane })
            pane.start()
        }
        displayedSession = selected
        updateHeader(); updatePaneFocus()
        DispatchQueue.main.async { [weak self] in self?.focusTerminal() }
    }
    func focusTerminal() { window?.makeFirstResponder(selected?.activePane.terminal) }
    private func updateHeader() {
        guard let selected else { return }
        titleLabel.stringValue = selected.name
        titleLabel.toolTip = activePane.title.isEmpty ? selected.name : activePane.title
        directoryLabel.stringValue = abbreviatedPath(activePane.directory)
        directoryLabel.toolTip = activePane.directory
        window?.title = "\(activePane.title.isEmpty ? selected.name : activePane.title) — Mica"
        window?.representedURL = URL(fileURLWithPath: activePane.directory)
        let dimensions = activePane.terminal.terminalDimensions
        let shell = URL(fileURLWithPath: Settings.shell).lastPathComponent
        let position = selected.panes.firstIndex(where: { $0 === activePane }).map { $0 + 1 } ?? 1
        let split = selected.panes.count > 1 ? "   ·   Pane \(position) of \(selected.panes.count)\(selected.zoomed ? " · Focused" : "")" : ""
        statusLabel.stringValue = "\(activePane.exited ? "Shell ended" : shell)   ·   \(dimensions.cols) × \(dimensions.rows)\(split)"
    }
    private func updatePaneFocus() {
        guard let selected else { return }
        for pane in selected.panes {
            pane.layer?.borderWidth = 0
        }
    }
    private func refresh() {
        guard window?.occlusionState.contains(.visible) == true else { return }
        let previousDirectory = activePane.directory
        activePane.refreshDirectory()
        if previousDirectory != activePane.directory { reloadSidebar(); updateHeader(); onChange?() }
    }
    func applySettings() {
        NSApp.appearance = Settings.appearance
        applyTheme()
    }
    private func applyTheme() {
        content.layer?.backgroundColor = Palette.surface.withAlphaComponent(Palette.dark ? 0.72 : 0.76).cgColor
        sidebar.appearance = NSAppearance(named: Palette.dark ? .darkAqua : .aqua)
        titleLabel.textColor = Palette.ink
        directoryLabel.textColor = Palette.ink.withAlphaComponent(0.65)
        statusLabel.textColor = Palette.ink.withAlphaComponent(0.55)
        for button in [folderButton, settingsButton, sidebarToggle, newButton, searchButton, splitButton] {
            button.contentTintColor = Palette.ink.withAlphaComponent(0.7)
        }
        folderButton.attributedTitle = NSAttributedString(string: "New workspace", attributes: [
            .font: NSFont.systemFont(ofSize: 11, weight: .medium),
            .foregroundColor: Palette.ink.withAlphaComponent(0.75)
        ])
        sessions.flatMap(\.panes).forEach { $0.applySettings() }
        reloadSidebar(); updateHeader(); updatePaneFocus()
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }
    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        38
    }
    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        if case .session = rows[row] { return true }; return false
    }
    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { SelectionRow() }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        switch rows[row] {
        case .group(let workspace):
            let cell = NSTableCellView()
            let text = label("\(workspace.name)  \(workspace.sessions.count)", size: 11, weight: .medium)
            text.textColor = Palette.ink.withAlphaComponent(0.7)
            text.frame = NSRect(x: 12, y: 8, width: tableView.bounds.width - 24, height: 20)
            text.autoresizingMask = [.width]; cell.addSubview(text)
            return cell
        case .session(_, let session):
            let cell = tableView.makeView(withIdentifier: .init("session"), owner: self) as? SessionRowView ?? SessionRowView()
            cell.nameLabel.stringValue = session.name
            cell.nameLabel.textColor = Palette.ink
            cell.icon.contentTintColor = Palette.ink.withAlphaComponent(0.65)
            cell.nameLabel.font = .systemFont(ofSize: 13, weight: session === selected ? .medium : .regular)
            cell.nameLabel.toolTip = session.activePane.directory
            cell.setAccessibilityLabel("\(session.name), \(abbreviatedPath(session.activePane.directory))")
            return cell
        }
    }
    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !updatingSidebar else { return }
        let row = table.selectedRow
        guard row >= 0, row < rows.count, case .session(_, let session) = rows[row], session !== selected else { return }
        unzoom(); selected = session; updateSidebarSelection(); showSelected(); onChange?()
    }

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        guard rows.indices.contains(row), case .session(_, let session) = rows[row] else { return nil }
        let item = NSPasteboardItem()
        item.setString(session.id.uuidString, forType: sessionDragType)
        return item
    }
    private func draggedSession(_ info: NSDraggingInfo) -> (Workspace, TerminalSession)? {
        guard (info.draggingSource as? NSTableView) === table,
              let value = info.draggingPasteboard.string(forType: sessionDragType),
              let id = UUID(uuidString: value) else { return nil }
        for workspace in workspaces {
            if let session = workspace.sessions.first(where: { $0.id == id }) { return (workspace, session) }
        }
        return nil
    }
    private func dropTarget(row: Int, operation: NSTableView.DropOperation) -> (Workspace, Int)? {
        guard row >= 0, row <= rows.count else { return nil }
        if row == rows.count { return workspaces.last.map { ($0, $0.sessions.count) } }
        switch rows[row] {
        case .session(let workspace, let session):
            return workspace.sessions.firstIndex(where: { $0 === session }).map { (workspace, $0) }
        case .group(let workspace):
            if operation == .on { return (workspace, workspace.sessions.count) }
            if row == 0 { return (workspace, 0) }
            switch rows[row - 1] {
            case .group(let previous), .session(let previous, _): return (previous, previous.sessions.count)
            }
        }
    }
    func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int,
                   proposedDropOperation operation: NSTableView.DropOperation) -> NSDragOperation {
        guard draggedSession(info) != nil, dropTarget(row: row, operation: operation) != nil else { return [] }
        if row < rows.count, case .session = rows[row] {
            tableView.setDropRow(row, dropOperation: .above)
        } else if row == 0, operation == .above {
            tableView.setDropRow(1, dropOperation: .above)
        }
        return .move
    }
    func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int,
                   dropOperation operation: NSTableView.DropOperation) -> Bool {
        guard let (source, session) = draggedSession(info), let (target, index) = dropTarget(row: row, operation: operation),
              source.moveSession(session, to: target, at: index) else { return false }
        reloadSidebar(); onChange?()
        DispatchQueue.main.async { [weak self] in self?.focusTerminal() }
        return true
    }

    @objc func newSession() {
        activePane.refreshDirectory()
        let workspace = workspaces.first(where: { $0.sessions.contains(where: { $0 === selected }) }) ?? workspaces[0]
        addSession(directory: activePane.directory, workspace: workspace)
    }
    private func addSession(directory: String, workspace: Workspace) {
        unzoom()
        let session = TerminalSession(directory: directory)
        workspace.sessions.append(session); wire(session); selected = session
        reloadSidebar(); showSelected(); onChange?()
    }
    @objc func openWorkspace() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false
        panel.prompt = "Open workspace"; panel.message = "Choose a folder for a new workspace."
        panel.beginSheetModal(for: window!) { [weak self] response in
            guard response == .OK, let self, let url = panel.url else { return }
            if let workspace = self.workspaces.first(where: { $0.directory == url.path }) {
                self.addSession(directory: url.path, workspace: workspace)
            } else {
                let workspace = Workspace(name: url.lastPathComponent, directory: url.path)
                self.workspaces.append(workspace); self.addSession(directory: url.path, workspace: workspace)
            }
        }
    }
    @objc func toggleSidebar() { sidebarVisible.toggle(); layoutInterface() }
    @objc func splitRight() { split(vertical: true) }
    @objc func splitDown() { split(vertical: false) }
    private func split(vertical: Bool) {
        unzoom(); activePane.refreshDirectory()
        let pane = selected.split(vertical: vertical); wire(pane, session: selected)
        showSelected(); onChange?()
    }
    @objc func togglePaneZoom() {
        guard selected.panes.count > 1 else { return }
        if selected.zoomed { unzoom(); showSelected(); return }
        // Keep the complete split tree and put a placeholder in the pane's slot.
        guard let parent = activePane.superview as? NSSplitView,
              let index = parent.arrangedSubviews.firstIndex(of: activePane) else { return }
        let placeholder = NSView(frame: activePane.frame); placeholder.identifier = .init("zoom-placeholder")
        activePane.removeFromSuperview(); parent.insertArrangedSubview(placeholder, at: index)
        selected.zoomed = true; showSelected()
    }
    private func unzoom() {
        guard let selected, selected.zoomed else { return }
        func restore(_ view: NSView) {
            guard let split = view as? NSSplitView else { return }
            for child in split.arrangedSubviews {
                if child.identifier?.rawValue == "zoom-placeholder", let index = split.arrangedSubviews.firstIndex(of: child) {
                    activePane.removeFromSuperview(); child.removeFromSuperview(); split.insertArrangedSubview(activePane, at: index)
                } else { restore(child) }
            }
        }
        restore(selected.root); selected.zoomed = false
    }
    @objc func nextPane() { movePane(1) }
    @objc func previousPane() { movePane(-1) }
    private func movePane(_ delta: Int) {
        unzoom()
        let panes = selected.panes
        let current = panes.firstIndex(where: { $0 === activePane }) ?? 0
        selected.activePane = panes[(current + delta + panes.count) % panes.count]; showSelected()
    }
    @objc func nextSession() { moveSession(1) }
    @objc func previousSession() { moveSession(-1) }
    private func moveSession(_ delta: Int) {
        let list = sessions, current = list.firstIndex(where: { $0 === selected }) ?? 0
        unzoom(); selected = list[(current + delta + list.count) % list.count]; updateSidebarSelection(); showSelected(); onChange?()
    }
    @objc func selectSession(_ sender: NSMenuItem) {
        let index = sender.tag == 9 ? sessions.count - 1 : sender.tag - 1
        guard sessions.indices.contains(index) else { return }
        unzoom(); selected = sessions[index]; updateSidebarSelection(); showSelected()
    }
    @objc func closePane() {
        guard confirmClose(panes: [activePane]) else { return }
        unzoom()
        if selected.panes.count > 1 { selected.removeActivePane(); showSelected() }
        else { removeSession(selected) }
        onChange?()
    }
    private func removeSession(_ session: TerminalSession) {
        guard let workspace = workspaces.first(where: { $0.sessions.contains(where: { $0 === session }) }) else { return }
        unzoom(); session.stop(); workspace.sessions.removeAll { $0 === session }
        if sessions.isEmpty { allowClose = true; window?.performClose(nil); return }
        if selected === session { selected = sessions.first! }
        reloadSidebar(); showSelected()
    }
    func confirmClose(panes: [TerminalPane]) -> Bool {
        guard panes.contains(where: \.hasJobs) else { return true }
        let alert = NSAlert()
        alert.messageText = "Close running processes?"
        alert.informativeText = "This terminal has running or suspended jobs. Closing it will end those processes."
        alert.addButton(withTitle: "Keep Open"); alert.addButton(withTitle: "Close")
        return alert.runModal() == .alertSecondButtonReturn
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        allowClose || confirmClose(panes: sessions.flatMap(\.panes))
    }
    func windowWillClose(_ notification: Notification) {
        onChange?(); timer?.invalidate(); timer = nil
        sessions.forEach { $0.stop() }
        NotificationCenter.default.removeObserver(self)
        onClosed?()
    }
    @objc func find() { findAction(.showFindPanel) }
    @objc func findNext() { findAction(.next) }
    @objc func findPrevious() { findAction(.previous) }
    private func findAction(_ action: NSFindPanelAction) {
        let item = NSMenuItem(); item.tag = Int(action.rawValue)
        activePane.terminal.performFindPanelAction(item)
    }
    @objc func clearBuffer() { activePane.terminal.clearScrollback(); activePane.terminal.feed(text: "\u{1b}[2J\u{1b}[H"); activePane.terminal.send(txt: "\u{0c}") }
    @objc func resetTerminal() { activePane.terminal.feed(text: "\u{1b}c"); activePane.terminal.send(txt: "\u{0c}") }
    @objc func selectAllText() { activePane.terminal.selectAll() }
    @objc func zoomIn() { changeFontSize(1) }
    @objc func zoomOut() { changeFontSize(-1) }
    @objc func zoomReset() { Settings.defaults.set(14.0, forKey: "fontSize"); (NSApp.delegate as? AppDelegate)?.applySettings() }
    private func changeFontSize(_ delta: CGFloat) {
        Settings.defaults.set(Double(max(9, min(36, Settings.fontSize + delta))), forKey: "fontSize")
        (NSApp.delegate as? AppDelegate)?.applySettings()
    }
    @objc func openSettings() { (NSApp.delegate as? AppDelegate)?.showSettings() }
    @objc func revealDirectory() { NSWorkspace.shared.open(URL(fileURLWithPath: activePane.directory)) }
    @objc func copyDirectory() { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(activePane.directory, forType: .string) }
    @objc func exportBuffer() {
        let panel = NSSavePanel(); panel.nameFieldStringValue = "\(selected.name).txt"
        let data = activePane.terminal.getBufferAsData()
        panel.beginSheetModal(for: window!) { response in
            guard response == .OK, let url = panel.url else { return }
            do { try data.write(to: url, options: .atomic) }
            catch { NSAlert(error: error).runModal() }
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        guard table.clickedRow >= 0, table.clickedRow < rows.count else { return }
        switch rows[table.clickedRow] {
        case .session(_, let session):
            for (title, action) in [("Rename Session…", #selector(renameContextSession(_:))), ("Close Session", #selector(closeContextSession(_:)))] {
                let item = menu.addItem(withTitle: title, action: action, keyEquivalent: ""); item.target = self; item.representedObject = session
            }
        case .group(let workspace):
            let item = menu.addItem(withTitle: "New Session Here", action: #selector(newContextSession(_:)), keyEquivalent: "")
            item.target = self; item.representedObject = workspace
            let rename = menu.addItem(withTitle: "Rename Workspace…", action: #selector(renameContextWorkspace(_:)), keyEquivalent: "")
            rename.target = self; rename.representedObject = workspace
            let remove = menu.addItem(withTitle: "Close Workspace", action: #selector(closeContextWorkspace(_:)), keyEquivalent: "")
            remove.target = self; remove.representedObject = workspace
        }
    }
    private func askName(_ current: String, title: String, completion: @escaping (String) -> Void) {
        let alert = NSAlert(); alert.messageText = title
        let field = NSTextField(string: current); field.frame = NSRect(x: 0, y: 0, width: 280, height: 24)
        alert.accessoryView = field; alert.addButton(withTitle: "Rename"); alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: window!) { response in
            let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard response == .alertFirstButtonReturn, !name.isEmpty else { return }; completion(String(name.prefix(80)))
        }
    }
    @objc private func renameContextSession(_ sender: NSMenuItem) {
        guard let session = sender.representedObject as? TerminalSession else { return }
        askName(session.name, title: "Rename session") { [weak self] name in
            session.customName = name; self?.reloadSidebar(); self?.updateHeader(); self?.onChange?()
        }
    }
    @objc private func closeContextSession(_ sender: NSMenuItem) {
        guard let session = sender.representedObject as? TerminalSession, confirmClose(panes: session.panes) else { return }
        removeSession(session); onChange?()
    }
    @objc private func newContextSession(_ sender: NSMenuItem) {
        guard let workspace = sender.representedObject as? Workspace else { return }; addSession(directory: workspace.directory, workspace: workspace)
    }
    @objc private func renameContextWorkspace(_ sender: NSMenuItem) {
        guard let workspace = sender.representedObject as? Workspace else { return }
        askName(workspace.name, title: "Rename workspace") { [weak self] name in workspace.name = name; self?.reloadSidebar(); self?.onChange?() }
    }
    @objc private func closeContextWorkspace(_ sender: NSMenuItem) {
        guard let workspace = sender.representedObject as? Workspace, confirmClose(panes: workspace.sessions.flatMap(\.panes)) else { return }
        unzoom(); workspace.sessions.forEach { $0.stop() }; workspaces.removeAll { $0 === workspace }
        if sessions.isEmpty { allowClose = true; window?.performClose(nil) }
        else { selected = sessions[0]; reloadSidebar(); showSelected(); onChange?() }
    }
}
