import AppKit

@MainActor
final class PreferencesWindow: NSWindowController {
    private let changed: () -> Void
    private let theme = NSPopUpButton()
    private let font = NSPopUpButton()
    private let size = NSPopUpButton()
    private let history = NSPopUpButton()
    private let shell = NSTextField()
    private let option = NSButton(checkboxWithTitle: "Use Option as Meta", target: nil, action: nil)
    private let restore = NSButton(checkboxWithTitle: "Reopen workspaces and session folders", target: nil, action: nil)
    private let gpu = NSButton(checkboxWithTitle: "Use GPU rendering", target: nil, action: nil)
    private let tabPosition = NSSegmentedControl(labels: ["Sidebar", "Top bar"], trackingMode: .selectOne, target: nil, action: nil)
    private let errorLabel = label(size: 11)
    private let updateStatusLabel = label(size: 12)
    private let updateButton = NSButton(title: "Check for Updates", target: nil, action: nil)

    init(changed: @escaping () -> Void) {
        self.changed = changed
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 572), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        super.init(window: window)
        window.title = "Mica Settings"; window.center(); window.isReleasedWhenClosed = false
        let content = FlippedView(); window.contentView = content
        let title = label("Mica", size: 18, weight: .semibold)
        title.frame = NSRect(x: 28, y: 26, width: 450, height: 28); content.addSubview(title)
        let subtitle = label("Appearance and terminal behavior.", size: 12)
        subtitle.textColor = .secondaryLabelColor; subtitle.frame = NSRect(x: 28, y: 60, width: 450, height: 20); content.addSubview(subtitle)
        theme.addItems(withTitles: ["Light", "Dark", "System"])
        theme.selectItem(withTitle: Settings.defaults.string(forKey: "theme") ?? "Dark")
        font.addItem(withTitle: "System Mono")
        let families = ["Menlo", "Monaco", "Courier New"]
        for family in families where NSFont(name: family, size: 14) != nil { font.addItem(withTitle: family) }
        let savedFont = Settings.defaults.string(forKey: "fontName") ?? "System Mono"
        font.selectItem(withTitle: font.itemTitles.contains(savedFont) ? savedFont : "System Mono")
        size.addItems(withTitles: (9...36).map(String.init)); size.selectItem(withTitle: String(Int(Settings.fontSize)))
        history.addItems(withTitles: ["1000", "5000", "10000", "25000", "50000", "100000"])
        history.selectItem(withTitle: String(Settings.defaults.integer(forKey: "scrollback")))
        let rows: [(String, NSControl)] = [("Appearance", theme), ("Terminal font", font), ("Font size", size), ("Scrollback lines", history)]
        for (index, row) in rows.enumerated() {
            let y = CGFloat(104 + index * 38)
            let caption = label(row.0, size: 13); caption.frame = NSRect(x: 28, y: y + 3, width: 140, height: 22)
            content.addSubview(caption); row.1.frame = NSRect(x: 182, y: y, width: 306, height: 28)
            row.1.target = self; row.1.action = #selector(update); content.addSubview(row.1)
        }
        shell.stringValue = Settings.defaults.string(forKey: "shell") ?? ""
        shell.placeholderString = "Account login shell (\(Settings.shell))"
        shell.frame = NSRect(x: 182, y: 258, width: 306, height: 25)
        shell.target = self; shell.action = #selector(updateShell)
        shell.setAccessibilityLabel("Shell executable path")
        let shellLabel = label("Shell", size: 13); shellLabel.frame = NSRect(x: 28, y: 261, width: 140, height: 22)
        content.addSubview(shellLabel); content.addSubview(shell)
        let shellHint = label("Press Return to save. Used by new sessions.", size: 11)
        shellHint.textColor = .secondaryLabelColor; shellHint.frame = NSRect(x: 182, y: 288, width: 310, height: 18); content.addSubview(shellHint)
        for (index, pair) in [(option, "optionMeta"), (restore, "restore"), (gpu, "gpu")].enumerated() {
            pair.0.state = Settings.defaults.bool(forKey: pair.1) ? .on : .off
            pair.0.frame = NSRect(x: 28, y: CGFloat(325 + index * 30), width: 460, height: 24)
            pair.0.target = self; pair.0.action = #selector(update); content.addSubview(pair.0)
        }
        let tabPositionLabel = label("Tab position", size: 13)
        tabPositionLabel.frame = NSRect(x: 28, y: 435, width: 140, height: 22)
        content.addSubview(tabPositionLabel)
        tabPosition.controlSize = .large
        tabPosition.frame = NSRect(x: 182, y: 424, width: 306, height: 44)
        tabPosition.setAccessibilityLabel("Tab position")
        tabPosition.setImage(Self.tabPositionPreview(top: false), forSegment: 0)
        tabPosition.setImage(Self.tabPositionPreview(top: true), forSegment: 1)
        tabPosition.setWidth(153, forSegment: 0)
        tabPosition.setWidth(153, forSegment: 1)
        tabPosition.selectedSegment = Settings.defaults.bool(forKey: "topTabs") ? 1 : 0
        tabPosition.target = self
        tabPosition.action = #selector(updateTabPosition)
        content.addSubview(tabPosition)
        errorLabel.frame = NSRect(x: 28, y: 472, width: 460, height: 18)
        errorLabel.textColor = .systemRed; content.addSubview(errorLabel)

        let updatesLabel = label("Updates", size: 13)
        updatesLabel.frame = NSRect(x: 28, y: 506, width: 140, height: 22)
        content.addSubview(updatesLabel)

        updateStatusLabel.textColor = .secondaryLabelColor
        updateStatusLabel.lineBreakMode = .byTruncatingTail
        updateStatusLabel.frame = NSRect(x: 182, y: 506, width: 170, height: 22)
        content.addSubview(updateStatusLabel)

        updateButton.bezelStyle = .rounded
        updateButton.frame = NSRect(x: 358, y: 502, width: 130, height: 28)
        updateButton.target = self
        updateButton.action = #selector(handleUpdateButton)
        content.addSubview(updateButton)

        AppUpdater.shared.onStateChange = { [weak self] state in
            self?.applyUpdaterState(state)
        }
        applyUpdaterState(AppUpdater.shared.state)
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc private func update() {
        Settings.defaults.set(theme.titleOfSelectedItem, forKey: "theme")
        Settings.defaults.set(font.titleOfSelectedItem, forKey: "fontName")
        Settings.defaults.set(Double(size.titleOfSelectedItem ?? "14"), forKey: "fontSize")
        Settings.defaults.set(Int(history.titleOfSelectedItem ?? "10000"), forKey: "scrollback")
        Settings.defaults.set(option.state == .on, forKey: "optionMeta")
        Settings.defaults.set(restore.state == .on, forKey: "restore")
        Settings.defaults.set(gpu.state == .on, forKey: "gpu")
        changed()
    }
    @objc private func updateTabPosition() {
        Settings.defaults.set(tabPosition.selectedSegment == 1, forKey: "topTabs")
        changed()
    }

    private static func tabPositionPreview(top: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 36, height: 24), flipped: false) { _ in
            NSColor.black.setStroke()
            NSColor.black.setFill()
            let outline = NSBezierPath(roundedRect: NSRect(x: 1.5, y: 2.5, width: 33, height: 19), xRadius: 4, yRadius: 4)
            outline.lineWidth = 1
            outline.stroke()

            for index in 0..<3 {
                let offset = CGFloat(index)
                let tab = top
                    ? NSRect(x: 6 + offset * 8, y: 15, width: 6, height: 3)
                    : NSRect(x: 5, y: 15 - offset * 4, width: 7, height: 2.5)
                NSBezierPath(roundedRect: tab, xRadius: 1.25, yRadius: 1.25).fill()
            }
            let divider = NSBezierPath()
            divider.move(to: top ? NSPoint(x: 2, y: 12) : NSPoint(x: 16, y: 3))
            divider.line(to: top ? NSPoint(x: 34, y: 12) : NSPoint(x: 16, y: 21))
            divider.lineWidth = 1
            divider.stroke()
            return true
        }
        image.isTemplate = true
        return image
    }

    @objc private func updateShell() {
        let path = shell.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard path.isEmpty || (path.hasPrefix("/") && FileManager.default.isExecutableFile(atPath: path)) else {
            errorLabel.stringValue = "Enter an absolute path to an executable shell."; return
        }
        errorLabel.stringValue = ""; Settings.defaults.set(path, forKey: "shell"); changed()
    }

    @objc private func handleUpdateButton() {
        switch AppUpdater.shared.state {
        case .available:
            AppUpdater.shared.installAvailableUpdate()
        default:
            AppUpdater.shared.checkForUpdates()
        }
    }

    private func applyUpdaterState(_ state: AppUpdater.State) {
        switch state {
        case .idle(let version):
            updateStatusLabel.textColor = .secondaryLabelColor
            updateStatusLabel.stringValue = "Version \(version)"
            updateButton.title = "Check for Updates"
            updateButton.isEnabled = true
        case .checking:
            updateStatusLabel.textColor = .secondaryLabelColor
            updateStatusLabel.stringValue = "Checking…"
            updateButton.title = "Checking…"
            updateButton.isEnabled = false
        case .upToDate(let version):
            updateStatusLabel.textColor = .secondaryLabelColor
            updateStatusLabel.stringValue = "Mica \(version) is up to date"
            updateButton.title = "Check for Updates"
            updateButton.isEnabled = true
        case .available(let version, _):
            updateStatusLabel.textColor = .labelColor
            updateStatusLabel.stringValue = "Update available: \(version)"
            updateButton.title = "Install Update"
            updateButton.isEnabled = true
        case .downloading(let version):
            updateStatusLabel.textColor = .secondaryLabelColor
            updateStatusLabel.stringValue = "Downloading \(version)…"
            updateButton.title = "Downloading…"
            updateButton.isEnabled = false
        case .installing(let version):
            updateStatusLabel.textColor = .secondaryLabelColor
            updateStatusLabel.stringValue = "Installing \(version)…"
            updateButton.title = "Installing…"
            updateButton.isEnabled = false
        case .error(let message):
            updateStatusLabel.textColor = .systemRed
            updateStatusLabel.stringValue = message
            updateStatusLabel.toolTip = message
            updateButton.title = "Try Again"
            updateButton.isEnabled = true
        }
    }
}
