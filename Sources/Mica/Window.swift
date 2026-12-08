import AppKit
import SwiftTerm

private enum SidebarRow {
    case group(Workspace)
    case session(Workspace, TerminalSession)
}

private let sessionDragType = NSPasteboard.PasteboardType("app.mica.terminal.session")

private enum ToolbarID {
    static let leadingControls = NSToolbarItem.Identifier("leadingControls")
    static let session = NSToolbarItem.Identifier("session")
    static let find = NSToolbarItem.Identifier("find")
    static let split = NSToolbarItem.Identifier("split")
}

private final class ToolbarIconButton: NSButton {
    private var trackingArea: NSTrackingArea?
    private var isHovered = false

    init(symbol: String, pointSize: CGFloat = 17.5, help: String, target: AnyObject?, action: Selector) {
        super.init(frame: .zero)
        self.image = configuredSymbol(symbol, pointSize: pointSize, weight: .regular, description: help)
        self.title = ""
        self.imagePosition = .imageOnly
        self.bezelStyle = .accessoryBarAction
        self.isBordered = false
        self.target = target
        self.action = action
        self.toolTip = help
        self.setAccessibilityLabel(help)
        self.wantsLayer = true
        self.layer?.cornerRadius = 14
        self.layer?.cornerCurve = .continuous
        self.layer?.masksToBounds = true
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        layer?.cornerRadius = min(bounds.width, bounds.height) / 2
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        updateHighlight(animated: true)
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        updateHighlight(animated: true)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil && isHovered {
            isHovered = false
            updateHighlight(animated: false)
        }
    }

    override func highlight(_ flag: Bool) {
        super.highlight(flag)
        updateHighlight(animated: false)
    }

    func updateHighlight(animated: Bool = false) {
        contentTintColor = Palette.dark ? NSColor.white.withAlphaComponent(0.92) : NSColor.black.withAlphaComponent(0.88)
        let bg: NSColor
        if isHighlighted {
            bg = Palette.dark ? NSColor.white.withAlphaComponent(0.20) : NSColor.black.withAlphaComponent(0.14)
        } else if isHovered {
            bg = Palette.dark ? NSColor.white.withAlphaComponent(0.11) : NSColor.black.withAlphaComponent(0.08)
        } else {
            bg = .clear
        }
        if animated {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.14
                context.allowsImplicitAnimation = true
                layer?.backgroundColor = bg.cgColor
            }
        } else {
            layer?.backgroundColor = bg.cgColor
        }
    }
}

private final class PassthroughVisualEffectView: NSVisualEffectView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

private final class SidebarDivider: NSView {
    var onResize: ((CGFloat) -> Void)?
    var onFinishResize: (() -> Void)?
    private var lastMouseX: CGFloat = 0

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .resizeLeftRight)
    }
    override func mouseDown(with event: NSEvent) {
        lastMouseX = event.locationInWindow.x
    }
    override func mouseDragged(with event: NSEvent) {
        let x = event.locationInWindow.x
        onResize?(x - lastMouseX)
        lastMouseX = x
    }
    override func mouseUp(with event: NSEvent) {
        onFinishResize?()
    }
}

private func makeFooterFadeMask(height: CGFloat) -> NSImage {
    let sideFade: CGFloat = 16
    let peak = NSColor.black.withAlphaComponent(0.8)
    let vertical = NSGradient(colorsAndLocations: (.clear, 0), (peak, 0.24),
                              (peak, 0.36), (NSColor.black.withAlphaComponent(0.3), 0.65), (.clear, 1))
    let horizontal = NSImage(size: NSSize(width: sideFade * 2 + 1, height: height), flipped: false) { rect in
        let gradient = NSGradient(colorsAndLocations: (.clear, 0), (.black, sideFade / rect.width),
                                  (.black, 1 - sideFade / rect.width), (.clear, 1))
        gradient?.draw(from: NSPoint(x: rect.minX, y: rect.midY),
                       to: NSPoint(x: rect.maxX, y: rect.midY), options: [])
        return true
    }
    let mask = NSImage(size: horizontal.size, flipped: false) { rect in
        vertical?.draw(from: NSPoint(x: rect.midX, y: rect.minY),
                       to: NSPoint(x: rect.midX, y: rect.maxY), options: [])
        horizontal.draw(in: rect, from: .zero, operation: .destinationIn, fraction: 1)
        return true
    }
    mask.capInsets = NSEdgeInsets(top: 0, left: sideFade, bottom: 0, right: sideFade)
    return mask
}

private struct SymbolCacheKey: Hashable {
    let name: String
    let pointSize: CGFloat
    let weightRaw: CGFloat
}

@MainActor
private var symbolImageCache: [SymbolCacheKey: NSImage] = [:]

@MainActor
private func configuredSymbol(_ name: String, pointSize: CGFloat = 13.5, weight: NSFont.Weight = .medium, description: String? = nil) -> NSImage {
    let key = SymbolCacheKey(name: name, pointSize: pointSize, weightRaw: weight.rawValue)
    if let cached = symbolImageCache[key] {
        return cached
    }
    let base = NSImage(systemSymbolName: name, accessibilityDescription: description)
        ?? NSImage(systemSymbolName: "folder", accessibilityDescription: description)!
    let configured = base.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight)) ?? base
    symbolImageCache[key] = configured
    return configured
}

private func resolveDirectorySymbol(for dir: String) -> String {
    if dir == userHomePath { return "house" }
    if dir == userHomePath + "/Desktop" { return "macwindow" }
    if dir == userHomePath + "/Downloads" { return "arrow.down.circle" }
    if dir == userHomePath + "/Documents" { return "doc" }
    if dir == "/Applications" || dir == userHomePath + "/Applications" { return "square.grid.2x2" }

    let fm = FileManager.default
    let url = URL(fileURLWithPath: dir)
    if fm.fileExists(atPath: url.appendingPathComponent("Package.swift").path) {
        return "swift"
    }
    for marker in ["package.json", "Cargo.toml", "pyproject.toml", "requirements.txt", "go.mod", "Makefile", "CMakeLists.txt", "pom.xml", "build.gradle"] {
        if fm.fileExists(atPath: url.appendingPathComponent(marker).path) {
            return "chevron.left.forwardslash.chevron.right"
        }
    }
    for marker in ["Dockerfile", "docker-compose.yml", "compose.yaml", "compose.yml"] {
        if fm.fileExists(atPath: url.appendingPathComponent(marker).path) {
            return "shippingbox"
        }
    }
    if fm.fileExists(atPath: url.appendingPathComponent(".git").path) {
        return "arrow.triangle.branch"
    }
    return "folder"
}

func agentLogo(for command: String) -> String? {
    switch command {
    case "opencode", "opencode-darwin-arm64", "opencode-darwin-x64": return "logo:opencode"
    case "claude", "claude-code": return "logo:claude-color"
    case "codex", "codex-aarch64-apple-darwin", "codex-x86_64-apple-darwin": return "logo:codex-color"
    case "gpt", "chatgpt": return "logo:openai"
    case "gemini", "gemini-cli": return "logo:gemini-color"
    case "copilot", "github-copilot": return "logo:githubcopilot"
    case "cursor", "cursor-agent": return "logo:cursor"
    case "aider": return "logo:aider"
    case "goose": return "logo:goose"
    case "amp": return "logo:amp-color"
    case "qwen", "qwen-code": return "logo:qwen-color"
    default: return nil
    }
}

@MainActor
private var agentLogoCache: [String: NSImage] = [:]

@MainActor
private func sessionIcon(_ name: String) -> NSImage {
    guard name.hasPrefix("logo:") else { return configuredSymbol(name, pointSize: 12.5, weight: .medium) }
    if let cached = agentLogoCache[name] { return cached }
    let asset = String(name.dropFirst("logo:".count))
    let url = Bundle.module.url(forResource: asset, withExtension: "png", subdirectory: "AgentLogos")
    guard let url, let image = NSImage(contentsOf: url) else {
        return configuredSymbol("hammer", pointSize: 12.5, weight: .medium)
    }
    image.size = NSSize(width: 15, height: 15)
    image.isTemplate = asset != "aider" && !asset.hasSuffix("-color")
    agentLogoCache[name] = image
    return image
}

private typealias SessionSymbol = (name: String, isActive: Bool, isExited: Bool)

@MainActor
private func sessionSymbol(for session: TerminalSession) -> SessionSymbol {
    let pane = session.activePane
    if pane.exited { return ("exclamationmark.triangle", false, true) }

    let title = pane.title.lowercased()
    if let proc = pane.activeProcessName?.lowercased() {
        let base = proc.split(separator: "/").last.map(String.init) ?? proc
        let isShell = ["zsh", "-zsh", "bash", "-bash", "sh", "fish", "nu", "dash", "ksh", "tcsh", "csh", "login"].contains(base)
        if !isShell {
            if let icon = agentLogo(for: base) { return (icon, pane.workingAgentLogos.contains(icon), false) }
            let isGenericRuntime = ["node", "bun", "deno", "mainthread", "npm", "npx"].contains(base)
                || base.hasPrefix("python")
                || base.first?.isNumber == true
            if isGenericRuntime {
                let words = title.split { !$0.isLetter && !$0.isNumber && $0 != "-" }
                for word in words {
                    if let icon = agentLogo(for: String(word)) { return (icon, pane.workingAgentLogos.contains(icon), false) }
                }
            }
            if session.panes.count > 1 { return ("rectangle.split.2x1", true, false) }
            if isGenericRuntime {
                if title.contains("nvim") || title.contains("vim") || title.contains("helix") {
                    return ("doc.text", true, false)
                }
                if title.contains("lazygit") || title.contains("tig") {
                    return ("arrow.triangle.branch", true, false)
                }
                if title.contains("htop") || title.contains("btop") {
                    return ("waveform.path.ecg", true, false)
                }
            }
            switch base {
            case "vim", "nvim", "vi", "nano", "emacs", "hx", "micro", "pico", "code", "zed":
                return ("doc.text", true, false)
            case "ssh", "mosh", "scp", "sftp", "telnet", "nc", "curl", "wget", "tailscale", "ping", "traceroute", "ngrok", "cloudflared":
                return ("network", true, false)
            case "git", "lazygit", "tig", "gh", "jj", "hg":
                return ("arrow.triangle.branch", true, false)
            case "docker", "podman", "kubectl", "k9s", "helm", "terraform", "tofu":
                return ("shippingbox", true, false)
            case "top", "htop", "btop", "glances", "nvtop", "asitop", "bmon":
                return ("waveform.path.ecg", true, false)
            case "man", "less", "more", "bat":
                return ("book", true, false)
            case "psql", "sqlite3", "mysql", "redis-cli", "mongosh", "duckdb":
                return ("cylinder", true, false)
            case "swift", "swiftc", "cargo", "rustc", "xcodebuild", "make", "cmake", "ninja", "go", "node", "npm", "pnpm", "yarn", "bun", "python", "python3", "uv", "pip", "ruby", "deno", "java", "javac", "gradle", "mvn":
                return ("chevron.left.forwardslash.chevron.right", true, false)
            default:
                return ("hammer", true, false)
            }
        }
    }

    if session.panes.count > 1 { return ("rectangle.split.2x1", pane.hasJobs, false) }
    let dir = pane.directory
    if pane.cachedDirectoryForSymbol != dir {
        pane.cachedDirectoryForSymbol = dir
        pane.cachedDirectorySymbol = resolveDirectorySymbol(for: dir)
    }
    return (pane.cachedDirectorySymbol, false, false)
}

private extension NSView {
    var sidebarScrollerRightPad: CGFloat {
        guard let scroll = enclosingScrollView, scroll.hasVerticalScroller else { return 0 }
        return scroll.scrollerStyle == .legacy ? 0 : 9
    }
}

private func iconTint(symbol: (name: String, isActive: Bool, isExited: Bool), selected: Bool) -> NSColor {
    if symbol.isExited { return NSColor.systemOrange.withAlphaComponent(selected ? 0.95 : 0.8) }
    return selected ? Palette.ink.withAlphaComponent(0.95) : Palette.ink.withAlphaComponent(Palette.dark ? 0.62 : 0.72)
}

private final class WorkspaceRowView: NSTableCellView {
    let titleLabel = label(size: 11, weight: .semibold)
    let countLabel = label(size: 10.5, weight: .medium)
    var topInset: CGFloat = 0
    private var lastTitle = ""
    private var lastCount = ""
    private var lastDark: Bool?

    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        identifier = .init("workspace")
        titleLabel.lineBreakMode = .byTruncatingTail
        countLabel.alignment = .right
        addSubview(titleLabel)
        addSubview(countLabel)
    }
    required init?(coder: NSCoder) { fatalError() }

    func configure(name: String, count: Int, topInset: CGFloat) {
        if self.topInset != topInset {
            self.topInset = topInset
            needsLayout = true
        }
        if lastTitle != name {
            lastTitle = name
            titleLabel.stringValue = name
        }
        let countText = "\(count)"
        if lastCount != countText {
            lastCount = countText
            countLabel.stringValue = countText
        }
        let isDark = Palette.dark
        if lastDark != isDark {
            lastDark = isDark
            titleLabel.textColor = Palette.ink.withAlphaComponent(isDark ? 0.68 : 0.80)
            countLabel.textColor = Palette.ink.withAlphaComponent(isDark ? 0.42 : 0.62)
        }
    }

    override func layout() {
        super.layout()
        let scrollerPad = sidebarScrollerRightPad
        let centerY = topInset + (bounds.height - topInset) / 2
        countLabel.frame = NSRect(x: bounds.width - 35 - scrollerPad, y: round(centerY - 7.5), width: 26, height: 15)
        titleLabel.frame = NSRect(x: 9, y: round(centerY - 8), width: max(40, bounds.width - 47 - scrollerPad), height: 16)
    }
}

private final class LoadingDotsView: NSView {
    private var dots: [CALayer] = []
    private var isAnimating = false

    override var isFlipped: Bool { true }

    init(compact: Bool) {
        let dotSize: CGFloat = compact ? 3 : 4
        let gap: CGFloat = compact ? 2.5 : 3
        super.init(frame: NSRect(x: 0, y: 0, width: 3 * dotSize + 2 * gap, height: 6))
        wantsLayer = true
        for index in 0..<3 {
            let dot = CALayer()
            dot.bounds = CGRect(x: 0, y: 0, width: dotSize, height: dotSize)
            dot.anchorPoint = CGPoint(x: 0.5, y: 0.5)
            dot.position = CGPoint(x: CGFloat(index) * (dotSize + gap) + dotSize / 2, y: 3)
            dot.cornerRadius = dotSize / 2
            dot.opacity = 0.28
            layer?.addSublayer(dot)
            dots.append(dot)
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    func updateColor(_ color: NSColor) {
        let cg = color.cgColor
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for dot in dots {
            dot.backgroundColor = cg
        }
        CATransaction.commit()
    }

    func setAnimating(_ active: Bool) {
        let shouldAnimate = active && window != nil && !isHidden
        guard isAnimating != shouldAnimate else { return }
        isAnimating = shouldAnimate
        if shouldAnimate {
            let timing = CAMediaTimingFunction(name: .easeInEaseOut)
            for (index, dot) in dots.enumerated() {
                let anim = CAKeyframeAnimation(keyPath: "opacity")
                anim.values = [0.24, 0.72, 0.24, 0.24]
                anim.keyTimes = [0.0, 0.28, 0.56, 1.0]
                anim.timingFunctions = [timing, timing, timing]
                anim.duration = 1.2
                anim.repeatCount = .infinity
                anim.timeOffset = Double(2 - index) * 0.18
                anim.isRemovedOnCompletion = false
                dot.add(anim, forKey: "pulse")
            }
        } else {
            for dot in dots {
                dot.removeAnimation(forKey: "pulse")
            }
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            setAnimating(false)
        } else if !isHidden {
            setAnimating(true)
        }
    }
}

private final class SessionRowView: NSTableCellView {
    let icon = NSImageView(image: configuredSymbol("folder", pointSize: 12.5, weight: .medium))
    let nameLabel = label(size: 12.5)
    let closeButton: NSButton
    private let loadingDots: LoadingDotsView
    var onClose: (() -> Void)?
    private let isToolbarTab: Bool
    private var showsAgentLogo = false
    var isIconOnly = false {
        didSet {
            guard oldValue != isIconOnly else { return }
            nameLabel.isHidden = isIconOnly
            icon.isHidden = isIconOnly && isHovered
            needsLayout = true
        }
    }
    private var trackingArea: NSTrackingArea?
    private var isHovered = false
    private var isRunning = false
    private var lastSymbolKey = ""
    private var lastTitle = ""
    private var lastDirectory = ""
    private var lastDarkState: Bool?

    override var isFlipped: Bool { true }

    init(isToolbarTab: Bool = false) {
        self.isToolbarTab = isToolbarTab
        loadingDots = LoadingDotsView(compact: isToolbarTab)
        closeButton = NSButton(image: configuredSymbol("xmark", pointSize: 9.5, weight: .semibold, description: "Close session"), target: nil, action: nil)
        super.init(frame: .zero)
        identifier = .init("session")
        icon.contentTintColor = .secondaryLabelColor
        icon.imageScaling = .scaleProportionallyDown
        nameLabel.font = .systemFont(ofSize: 12.5, weight: .regular)
        loadingDots.isHidden = true
        closeButton.bezelStyle = .accessoryBarAction
        closeButton.isBordered = false
        closeButton.target = self
        closeButton.action = #selector(closeTapped)
        closeButton.toolTip = "Close session"
        closeButton.isHidden = true
        addSubview(icon)
        addSubview(nameLabel)
        addSubview(loadingDots)
        addSubview(closeButton)
        imageView = icon
        textField = nameLabel
    }
    required init?(coder: NSCoder) { fatalError() }

    @objc private func closeTapped() { onClose?() }

    override func prepareForReuse() {
        super.prepareForReuse()
        isRunning = false
        loadingDots.isHidden = true
        loadingDots.setAnimating(false)
        setHovered(false)
        onClose = nil
        lastSymbolKey = ""
        lastTitle = ""
        lastDirectory = ""
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            setHovered(false)
            loadingDots.setAnimating(false)
        } else {
            loadingDots.setAnimating(isRunning)
        }
    }

    func setHovered(_ hovered: Bool) {
        guard isHovered != hovered else { return }
        isHovered = hovered
        closeButton.isHidden = !hovered
        icon.isHidden = isIconOnly && hovered
        needsLayout = true
    }

    func updateAppearance(selected: Bool, symbol: (name: String, isActive: Bool, isExited: Bool), tint: NSColor) {
        let isDark = Palette.dark
        let symbolKey = "\(symbol.name)|\(symbol.isActive)|\(symbol.isExited)|\(selected)|\(isDark)"
        if lastSymbolKey != symbolKey {
            lastSymbolKey = symbolKey
            if isRunning != symbol.isActive {
                isRunning = symbol.isActive
                loadingDots.isHidden = !isRunning
                needsLayout = true
            }
            let usesAgentLogo = symbol.name.hasPrefix("logo:")
            if showsAgentLogo != usesAgentLogo {
                showsAgentLogo = usesAgentLogo
                if isToolbarTab { needsLayout = true }
            }
            icon.image = sessionIcon(symbol.name)
            icon.contentTintColor = tint
            nameLabel.textColor = selected ? Palette.ink : Palette.ink.withAlphaComponent(isDark ? 0.82 : 0.92)
            loadingDots.updateColor(Palette.ink.withAlphaComponent(selected ? 0.95 : 0.85))
            loadingDots.setAnimating(isRunning)
        }
        if lastDarkState != isDark {
            lastDarkState = isDark
            closeButton.contentTintColor = Palette.ink.withAlphaComponent(0.55)
        }
    }

    func configure(name: String, directory: String, selected: Bool, symbol: (name: String, isActive: Bool, isExited: Bool), tint: NSColor, onClose: (() -> Void)? = nil) {
        var needsA11y = false
        if lastTitle != name {
            lastTitle = name
            nameLabel.stringValue = name
            if isToolbarTab { toolTip = name }
            needsA11y = true
        }
        if lastDirectory != directory {
            lastDirectory = directory
            nameLabel.toolTip = directory
            needsA11y = true
        }
        if needsA11y {
            setAccessibilityLabel("\(name), \(abbreviatedPath(directory))")
        }
        if let onClose { self.onClose = onClose }
        updateAppearance(selected: selected, symbol: symbol, tint: tint)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard !isToolbarTab else { return }
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
    }
    override func mouseEntered(with event: NSEvent) { setHovered(true) }
    override func mouseExited(with event: NSEvent) { setHovered(false) }

    override func layout() {
        super.layout()
        let iconSize: CGFloat = 15
        if isToolbarTab {
            layoutToolbarTab(iconSize: showsAgentLogo ? 13 : iconSize)
            return
        }
        let scrollerPad = sidebarScrollerRightPad
        icon.frame = NSRect(x: 9, y: round((bounds.height - iconSize) / 2), width: iconSize, height: iconSize)
        closeButton.frame = NSRect(x: bounds.width - 25 - scrollerPad, y: round((bounds.height - 18) / 2), width: 18, height: 18)
        let dotsX = (isHovered ? (bounds.width - 48) : (bounds.width - 28)) - scrollerPad
        loadingDots.frame = NSRect(x: dotsX, y: round((bounds.height - 6) / 2), width: 18, height: 6)
        let trailing: CGFloat
        if isHovered {
            trailing = (isRunning ? 54 : 30) + scrollerPad
        } else {
            trailing = (isRunning ? 34 : 10) + scrollerPad
        }
        let textHeight = max(16, ceil(nameLabel.intrinsicContentSize.height))
        let textWidth = max(40, bounds.width - 30 - trailing)
        nameLabel.frame = NSRect(x: 30, y: (bounds.height - textHeight) / 2 + 1.5, width: textWidth, height: textHeight)
    }

    private func layoutToolbarTab(iconSize: CGFloat) {
        let iconCenterX = isIconOnly ? bounds.midX : 16
        let iconCenterY = bounds.midY - (isRunning ? 4 : 0)
        icon.frame = NSRect(x: iconCenterX - iconSize / 2, y: iconCenterY - iconSize / 2,
                            width: iconSize, height: iconSize)

        let closeCenterX = isIconOnly ? iconCenterX : bounds.width - 15
        let closeCenterY = isIconOnly ? iconCenterY : bounds.midY
        let closeSize: CGFloat = isIconOnly ? 22 : 18
        closeButton.frame = NSRect(x: closeCenterX - closeSize / 2, y: closeCenterY - closeSize / 2,
                                   width: closeSize, height: closeSize)
        let dotsY = isIconOnly ? closeButton.frame.maxY + 1 : icon.frame.maxY + 2
        loadingDots.setFrameOrigin(NSPoint(x: iconCenterX - loadingDots.frame.width / 2, y: dotsY))

        let textHeight = max(16, ceil(nameLabel.intrinsicContentSize.height))
        let textX: CGFloat = 28
        nameLabel.frame = NSRect(x: textX, y: (bounds.height - textHeight) / 2 + 1.5,
                                 width: max(0, closeButton.frame.minX - textX - 3), height: textHeight)
    }
}

private final class GroupRow: NSTableRowView {
    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }
    override func drawSelection(in dirtyRect: NSRect) {}
    override func drawBackground(in dirtyRect: NSRect) {}
}

private final class SelectionRow: NSTableRowView {
    private weak var tableView: NSTableView?
    private var glassView: NSView?
    private var trackingArea: NSTrackingArea?
    private var isHovered = false
    private var lastDarkAppearance: Bool?

    // The custom selection is translucent, so keep template icons in their
    // normal tint instead of AppKit's emphasized (white) selection style.
    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }

    init(tableView: NSTableView) {
        self.tableView = tableView
        super.init(frame: .zero)
        wantsLayer = true
    }
    required init?(coder: NSCoder) { fatalError() }

    override func prepareForReuse() {
        super.prepareForReuse()
        isHovered = false
        alphaValue = 1.0
        updatePill()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            setHovered(false)
        } else {
            layoutGlass()
        }
    }

    override var isSelected: Bool {
        didSet {
            if oldValue != isSelected { updatePill() }
        }
    }

    func setHovered(_ hovered: Bool) {
        guard isHovered != hovered else { return }
        isHovered = hovered
        updatePill()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
    }
    override func mouseEntered(with event: NSEvent) { setHovered(true) }
    override func mouseExited(with event: NSEvent) { setHovered(false) }

    override func layout() {
        super.layout()
        layoutGlass()
    }

    private func pillRect() -> NSRect {
        // AppKit can select a row before putting it in the table's view hierarchy.
        let rightInset = 1 + (tableView?.sidebarScrollerRightPad ?? 0)
        return NSRect(
            x: bounds.minX + 1,
            y: bounds.minY + 3,
            width: max(0, bounds.width - 1 - rightInset),
            height: max(0, bounds.height - 6)
        )
    }

    private func layoutGlass() {
        guard let glassView else { return }
        let pillFrame = pillRect()
        glassView.frame = pillFrame
        if #available(macOS 26.0, *), let glass = glassView as? NSGlassEffectView {
            glass.cornerRadius = floor(pillFrame.height / 2)
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        lastDarkAppearance = nil
        updatePill()
    }

    private func updatePill() {
        if #available(macOS 26.0, *) {
            if isSelected || isHovered {
                let glass: NSGlassEffectView
                if let existing = glassView as? NSGlassEffectView {
                    glass = existing
                } else {
                    let created = NSGlassEffectView()
                    created.style = .regular
                    created.tintColor = nil
                    addSubview(created, positioned: .below, relativeTo: nil)
                    glassView = created
                    glass = created
                    lastDarkAppearance = nil
                }
                layoutGlass()
                let isDark = Palette.dark
                if lastDarkAppearance != isDark {
                    lastDarkAppearance = isDark
                    glass.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
                }
                glass.isHidden = false
                glass.alphaValue = isSelected ? 1.0 : 0.55
            } else if let glass = glassView {
                glass.removeFromSuperview()
                glassView = nil
                lastDarkAppearance = nil
            }
        } else {
            needsDisplay = true
        }
    }

    override func drawSelection(in dirtyRect: NSRect) {
        if #available(macOS 26.0, *), glassView != nil { return }
        let pillFrame = pillRect()
        let radius = floor(pillFrame.height / 2)
        let path = NSBezierPath(roundedRect: pillFrame, xRadius: radius, yRadius: radius)
        (Palette.dark ? NSColor.white.withAlphaComponent(0.09) : NSColor.black.withAlphaComponent(0.06)).setFill()
        path.fill()
    }

    override func drawBackground(in dirtyRect: NSRect) {
        if #available(macOS 26.0, *), glassView != nil { return }
        guard !isSelected && isHovered else { return }
        let pillFrame = pillRect()
        let radius = floor(pillFrame.height / 2)
        let path = NSBezierPath(roundedRect: pillFrame, xRadius: radius, yRadius: radius)
        (Palette.dark ? NSColor.white.withAlphaComponent(0.045) : NSColor.black.withAlphaComponent(0.035)).setFill()
        path.fill()
    }
}

@MainActor
private func tabDragImage(for tab: TerminalSession, size: NSSize, selected: Bool,
                          toolbar: Bool = false, iconOnly: Bool = false) -> NSImage {
    let symbol = sessionSymbol(for: tab)
    let tint = iconTint(symbol: symbol, selected: selected)
    let baseIcon = sessionIcon(symbol.name)
    let usesLogo = symbol.name.hasPrefix("logo:")
    let dragIcon = usesLogo
        ? baseIcon
        : baseIcon.withSymbolConfiguration(NSImage.SymbolConfiguration(paletteColors: [tint])) ?? baseIcon
    let title = tab.name
    let isDark = Palette.dark
    let textColor = Palette.ink
    return NSImage(size: size, flipped: true) { rect in
        let pillRect = rect.insetBy(dx: 0.5, dy: 0.5)
        let radius = floor(pillRect.height / 2)
        let path = NSBezierPath(roundedRect: pillRect, xRadius: radius, yRadius: radius)
        (isDark ? NSColor(white: 0.20, alpha: 0.90) : NSColor(white: 0.99, alpha: 0.94)).setFill()
        path.fill()
        (isDark ? NSColor.white.withAlphaComponent(0.18) : NSColor.black.withAlphaComponent(0.10)).setStroke()
        path.lineWidth = 1
        path.stroke()

        let iconSize: CGFloat = toolbar && usesLogo ? 13 : 15
        let iconRect = NSRect(x: iconOnly ? floor((rect.width - iconSize) / 2) : 8, y: round((rect.height - iconSize) / 2), width: iconSize, height: iconSize)
        if usesLogo && dragIcon.isTemplate {
            // Tint inside an isolated image so the fill only affects the logo.
            let tintedLogo = NSImage(size: iconRect.size, flipped: true) { rect in
                dragIcon.draw(in: rect)
                if let context = NSGraphicsContext.current?.cgContext {
                    context.setBlendMode(.sourceIn)
                    context.setFillColor(tint.cgColor)
                    context.fill(rect)
                }
                return true
            }
            tintedLogo.draw(in: iconRect)
        } else {
            dragIcon.draw(in: iconRect)
        }

        guard !iconOnly else { return true }
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12.5, weight: .regular),
            .foregroundColor: textColor
        ]
        let attrStr = NSAttributedString(string: title, attributes: attrs)
        let strSize = attrStr.size()
        let textRect = NSRect(
            x: 29,
            y: round((rect.height - strSize.height) / 2),
            width: max(0, rect.width - 40),
            height: ceil(strSize.height)
        )
        attrStr.draw(with: textRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        return true
    }
}

private final class ToolbarTabRow: NSView {
    let cell = SessionRowView(isToolbarTab: true)
    var onSelect: (() -> Void)?
    var onDrag: ((NSEvent) -> Void)?
    private var mouseDownPoint: NSPoint?
    var isSelected = false {
        didSet {
            if oldValue != isSelected { updateHighlight() }
        }
    }
    private var isHovered = false
    private var hoverTrackingArea: NSTrackingArea?
    private var glassView: NSView?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        cell.nameLabel.lineBreakMode = .byTruncatingTail
        cell.frame = bounds
        addSubview(cell)
        setAccessibilityElement(true)
        setAccessibilityRole(.radioButton)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTrackingArea { removeTrackingArea(hoverTrackingArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverTrackingArea = area
    }

    override func mouseEntered(with event: NSEvent) { setHovered(true) }
    override func mouseExited(with event: NSEvent) { setHovered(false) }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateHighlight()
    }

    override func layout() {
        super.layout()
        let radius = bounds.height / 2
        layer?.cornerRadius = radius
        if #available(macOS 26.0, *), let glass = glassView as? NSGlassEffectView {
            glass.frame = bounds
            glass.cornerRadius = radius
        }
        // Lay out the same content rectangle whether the cell is hosted in glass or in the row.
        let contentBounds = glassView?.bounds ?? bounds
        if cell.frame != contentBounds {
            cell.frame = contentBounds
            cell.needsLayout = true
        }
    }

    override func setFrameSize(_ newSize: NSSize) {
        let sizeChanged = frame.size != newSize
        super.setFrameSize(newSize)
        if sizeChanged { needsLayout = true }
    }

    private func updateHighlight() {
        let dark = Palette.dark
        if #available(macOS 26.0, *) {
            if isSelected || isHovered {
                let glass: NSGlassEffectView
                if let existing = glassView as? NSGlassEffectView {
                    glass = existing
                } else {
                    glass = NSGlassEffectView(frame: bounds)
                    // Keep the same glass geometry when a hovered tab becomes selected.
                    glass.style = .regular
                    glass.cornerRadius = bounds.height / 2
                    glass.contentView = cell
                    addSubview(glass)
                    glassView = glass
                }
                glass.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            } else if let glass = glassView as? NSGlassEffectView {
                glass.contentView = nil
                glass.removeFromSuperview()
                glassView = nil
                cell.frame = bounds
                addSubview(cell)
            }
        }

        let fill: NSColor? = if isSelected {
            (dark ? NSColor.white : .black).withAlphaComponent(dark ? 0.15 : 0.10)
        } else if isHovered, glassView == nil {
            (dark ? NSColor.white : .black).withAlphaComponent(0.06)
        } else {
            nil
        }
        layer?.backgroundColor = fill?.cgColor
        cell.setHovered(isHovered)
        needsLayout = true
    }

    func setHovered(_ hovered: Bool) {
        guard isHovered != hovered else { return }
        isHovered = hovered
        updateHighlight()
    }
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        return hit === cell.closeButton ? hit : self
    }
    override var mouseDownCanMoveWindow: Bool { false }

    override func mouseDown(with event: NSEvent) {
        mouseDownPoint = event.locationInWindow
        onSelect?()
    }
    override func mouseDragged(with event: NSEvent) {
        guard let point = mouseDownPoint,
              hypot(event.locationInWindow.x - point.x, event.locationInWindow.y - point.y) >= 4 else { return }
        mouseDownPoint = nil
        onDrag?(event)
    }
    override func mouseUp(with event: NSEvent) { mouseDownPoint = nil }
    override func accessibilityPerformPress() -> Bool {
        onSelect?()
        return true
    }
}

private final class TopTabStrip: FlippedView, NSDraggingSource {
    private var tabs: [TerminalSession] = []
    private var visibleTabs: [Int: ToolbarTabRow] = [:]
    private var overflowIndices: [Int] = []
    private weak var draggedRow: ToolbarTabRow?
    private var animatesReorder = false
    private let dropMarker = CALayer()
    private weak var selectedSession: TerminalSession?
    private let tabSpacing: CGFloat = 6
    private let minimumTabWidth: CGFloat = 48
    private let buttonWidth: CGFloat = 36
    private lazy var newTabButton = glassButton("plus", help: "New session (⌘T)", circle: true,
                                                target: self, action: #selector(addTab))
    private lazy var overflowButton = glassButton("ellipsis", help: "More tabs", circle: true,
                                                  target: self, action: #selector(showOverflow))
    var onMove: ((TerminalSession, TerminalSession, Bool) -> Bool)?
    var onNewTab: (() -> Void)?
    var onSelect: ((TerminalSession) -> Void)?
    var onClose: ((TerminalSession) -> Void)?
    var makeMenu: ((TerminalSession) -> NSMenu)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        dropMarker.isHidden = true
        dropMarker.cornerRadius = 1
        dropMarker.zPosition = 1
        layer?.addSublayer(dropMarker)
        registerForDraggedTypes([sessionDragType])
        overflowButton.isHidden = true
        addSubview(overflowButton)
        newTabButton.image = configuredSymbol("plus", description: "New session")
        addSubview(newTabButton)
        setAccessibilityLabel("Terminal tabs")
    }
    required init?(coder: NSCoder) { fatalError() }

    override func setFrameSize(_ newSize: NSSize) {
        let sizeChanged = frame.size != newSize
        super.setFrameSize(newSize)
        if sizeChanged { needsLayout = true }
    }

    func reload(_ sessions: [TerminalSession], selected: TerminalSession) {
        if !tabs.elementsEqual(sessions, by: { $0 === $1 }) {
            let newIndices = Dictionary(uniqueKeysWithValues: sessions.enumerated().map { ($1.id, $0) })
            var relocated: [Int: ToolbarTabRow] = [:]
            for (index, row) in visibleTabs {
                if let newIndex = newIndices[tabs[index].id] {
                    relocated[newIndex] = row
                } else {
                    row.removeFromSuperview()
                }
            }
            visibleTabs = relocated
            tabs = sessions
        }
        selectedSession = selected
        needsLayout = true
        refreshVisibleTabs()
    }
    func select(_ session: TerminalSession) {
        guard selectedSession !== session else { return }
        selectedSession = session
        needsLayout = true
        refreshVisibleTabs()
    }
    func update(_ session: TerminalSession) {
        guard let index = tabs.firstIndex(where: { $0 === session }), let row = visibleTabs[index] else { return }
        configure(row, for: session)
    }
    func refreshVisibleTabs(symbolFor: @MainActor (TerminalSession) -> SessionSymbol = sessionSymbol(for:)) {
        for (index, row) in visibleTabs {
            let session = tabs[index]
            configure(row, for: session, symbol: symbolFor(session))
        }
    }
    func clear() {
        visibleTabs.values.forEach { $0.removeFromSuperview() }
        visibleTabs.removeAll()
        tabs.removeAll()
        overflowIndices.removeAll()
        overflowButton.isHidden = true
        selectedSession = nil
    }
    private func beginTabDrag(_ session: TerminalSession, from row: ToolbarTabRow, event: NSEvent) {
        let pasteboardItem = NSPasteboardItem()
        pasteboardItem.setString(session.id.uuidString, forType: sessionDragType)
        let item = NSDraggingItem(pasteboardWriter: pasteboardItem)
        let image = tabDragImage(for: session, size: row.bounds.size, selected: row.isSelected,
                                 toolbar: true, iconOnly: row.cell.isIconOnly)
        item.setDraggingFrame(row.frame, contents: image)
        draggedRow = row
        row.alphaValue = 0.30
        let drag = beginDraggingSession(with: [item], event: event, source: self)
        drag.draggingFormation = .none
        drag.animatesToStartingPositionsOnCancelOrFail = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .withinApplication ? .move : []
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        draggedRow?.alphaValue = 1
        draggedRow = nil
        dropMarker.isHidden = true
        needsLayout = true
    }

    private func dropTarget(for info: NSDraggingInfo) -> (index: Int, after: Bool, markerX: CGFloat)? {
        guard (info.draggingSource as? TopTabStrip) === self else { return nil }
        let point = convert(info.draggingLocation, from: nil)
        guard bounds.contains(point) else { return nil }
        let x = point.x
        let ordered = visibleTabs.keys.sorted()
        guard let last = ordered.last, let lastRow = visibleTabs[last], x <= lastRow.frame.maxX + tabSpacing else { return nil }
        for index in ordered {
            guard let row = visibleTabs[index], x < row.frame.midX else { continue }
            return (index, false, max(1, row.frame.minX - tabSpacing / 2))
        }
        return (last, true, lastRow.frame.maxX + tabSpacing / 2)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard let target = dropTarget(for: sender) else {
            dropMarker.isHidden = true
            return []
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        dropMarker.backgroundColor = Palette.ink.withAlphaComponent(0.8).cgColor
        dropMarker.frame = NSRect(x: target.markerX - 1, y: 7, width: 2, height: bounds.height - 14)
        dropMarker.isHidden = false
        CATransaction.commit()
        return .move
    }

    override func draggingExited(_ sender: NSDraggingInfo?) { dropMarker.isHidden = true }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        dropMarker.isHidden = true
        guard let target = dropTarget(for: sender),
              let id = sender.draggingPasteboard.string(forType: sessionDragType),
              let source = tabs.first(where: { $0.id.uuidString == id }) else { return false }
        animatesReorder = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        defer { animatesReorder = false }
        let moved = onMove?(source, tabs[target.index], target.after) ?? false
        if moved { layoutSubtreeIfNeeded() }
        return moved
    }

    @objc private func addTab() { onNewTab?() }

    @objc private func showOverflow() {
        let menu = NSMenu()
        for index in overflowIndices where tabs.indices.contains(index) {
            let session = tabs[index]
            let item = menu.addItem(withTitle: session.name, action: #selector(selectFromOverflow(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = session
            item.image = sessionIcon(sessionSymbol(for: session).name)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: overflowButton.bounds.minY), in: overflowButton)
    }

    @objc private func selectFromOverflow(_ sender: NSMenuItem) {
        if let session = sender.representedObject as? TerminalSession { onSelect?(session) }
    }

    private func configure(_ row: ToolbarTabRow, for session: TerminalSession, symbol: SessionSymbol? = nil) {
        let selected = session === selectedSession
        let symbol = symbol ?? sessionSymbol(for: session)
        row.isSelected = selected
        row.setAccessibilityValue(selected ? 1 : 0)
        row.setAccessibilityLabel(session.name)
        row.cell.configure(name: session.name, directory: session.activePane.directory, selected: selected,
                           symbol: symbol, tint: iconTint(symbol: symbol, selected: selected))
    }

    override func layout() {
        super.layout()
        let width = max(0, bounds.width - buttonWidth - tabSpacing)
        let minimumStep = minimumTabWidth + tabSpacing
        let fullCapacity = max(0, Int((width + tabSpacing) / minimumStep))
        let needsOverflow = fullCapacity < tabs.count
        let count = needsOverflow ? max(0, Int((width - buttonWidth) / minimumStep)) : tabs.count
        let selectedIndex = tabs.firstIndex { $0 === selectedSession }
        var indices = Array(tabs.indices.prefix(count))
        if let selectedIndex, selectedIndex >= count, !indices.isEmpty {
            indices[indices.count - 1] = selectedIndex
        }
        let visible = Set(indices)
        overflowIndices = needsOverflow ? tabs.indices.filter { !visible.contains($0) } : []
        for index in visibleTabs.keys.filter({ !visible.contains($0) }) {
            visibleTabs.removeValue(forKey: index)?.removeFromSuperview()
        }

        let reserved = needsOverflow ? buttonWidth + tabSpacing : 0
        let gaps = CGFloat(max(0, count - 1)) * tabSpacing
        let availablePerTab = (width - reserved - gaps) / CGFloat(max(1, count))
        let iconOnly = availablePerTab < 72
        let tabWidth = min(144, floor(availablePerTab))
        var x: CGFloat = 0
        let pointer = window.flatMap { window in
            window.isKeyWindow ? convert(window.mouseLocationOutsideOfEventStream, from: nil) : nil
        }
        for index in indices {
            let frame = NSRect(x: x, y: 0, width: tabWidth, height: bounds.height)
            let row: ToolbarTabRow
            if let existing = visibleTabs[index] {
                row = existing
                if row.frame != frame {
                    let offset = row.frame.minX - frame.minX
                    row.frame = frame
                    if animatesReorder, offset != 0 {
                        let slide = CABasicAnimation(keyPath: "transform.translation.x")
                        slide.fromValue = offset
                        slide.toValue = 0
                        slide.duration = 0.16
                        slide.timingFunction = CAMediaTimingFunction(name: .easeOut)
                        row.layer?.add(slide, forKey: "tabReorder")
                    }
                }
            } else {
                let session = tabs[index]
                row = ToolbarTabRow(frame: frame)
                row.onSelect = { [weak self, weak session] in
                    if let session { self?.onSelect?(session) }
                }
                row.onDrag = { [weak self, weak session, weak row] event in
                    if let session, let row { self?.beginTabDrag(session, from: row, event: event) }
                }
                row.cell.onClose = { [weak self, weak session] in
                    if let session { self?.onClose?(session) }
                }
                row.menu = makeMenu?(session)
                visibleTabs[index] = row
                addSubview(row)
                configure(row, for: session)
            }
            row.cell.isIconOnly = iconOnly
            row.setHovered(draggedRow == nil && (pointer.map { frame.contains($0) } ?? false))
            x += tabWidth + tabSpacing
        }
        newTabButton.frame = NSRect(x: x, y: 0, width: buttonWidth, height: bounds.height)
        overflowButton.isHidden = !needsOverflow
        if needsOverflow {
            overflowButton.frame = NSRect(x: x + buttonWidth + tabSpacing, y: 0,
                                          width: buttonWidth, height: bounds.height)
        }
    }
}

@MainActor
final class TerminalWindow: NSWindowController, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate, NSToolbarDelegate {
    var workspaces: [Workspace] = []
    var selected: TerminalSession!
    private var rows: [SidebarRow] = []
    private let canvas = FlippedView()
    private let backdrop = NSVisualEffectView()
    private let sidebarContainer: NSView
    private let sidebar = FlippedView()
    private let sidebarDivider = SidebarDivider()
    private let content = FlippedView()
    private let terminalHost = FlippedView()
    private let sessionHeader = NSView()
    private let topTabs = TopTabStrip()
    private let titleLabel = label(size: 13, weight: .medium)
    private let statusLabel = label(size: 11)
    private let table = NSTableView()
    private let scroll = NSScrollView()
    private let settingsButton: NSButton
    private let footerBlur = PassthroughVisualEffectView()
    private let footerBlurHeight: CGFloat = 84
    private let scrollMaskLayer = CAGradientLayer()
    private let leadingGlassBar = FlippedView(frame: NSRect(x: 0, y: 0, width: 124, height: 36))
    private var leadingGlassEffect: NSView?
    private var leadingButtons: [ToolbarIconButton] = []
    private var showsTopTabs = Settings.defaults.bool(forKey: "topTabs")
    private var sidebarModeSidebarVisible = true
    private var topModeSidebarVisible = false
    private var sidebarVisible: Bool { showsTopTabs ? topModeSidebarVisible : sidebarModeSidebarVisible }
    private var preferredSidebarWidth = CGFloat(Settings.defaults.double(forKey: "sidebarWidth"))
    private var timer: Timer?
    private var allowClose = false
    private var updatingSidebar = false
    private var draggingRow: Int?
    private var sessionMaxWidthConstraint: NSLayoutConstraint?
    private var topTabsWidthConstraint: NSLayoutConstraint?
    private var sessionHeaderHeightConstraint: NSLayoutConstraint?
    private var lastHeaderTitle = ""
    private var lastHeaderDirectory = ""
    private var lastHeaderStatus = ""
    private weak var displayedSession: TerminalSession?
    var onChange: (() -> Void)?
    var onClosed: (() -> Void)?

    init(saved: [SavedWorkspace]? = nil) {
        sidebarContainer = FlippedView()
        settingsButton = glassButton("gearshape", help: "Settings (⌘,)", circle: true, target: nil, action: #selector(openSettings))
        settingsButton.image = configuredSymbol("gearshape", pointSize: 13.5, weight: .medium, description: "Settings (⌘,)")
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
            let workspace = Workspace(name: "Personal", directory: userHomePath)
            let session = TerminalSession(directory: workspace.directory)
            workspace.sessions.append(session); workspaces = [workspace]; wire(session)
        }
        selected = sessions.first!
        showSelected()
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
        topTabs.onMove = { [weak self] session, neighbor, after in
            guard let self,
                  let source = self.workspaces.first(where: { $0.sessions.contains(where: { $0 === session }) }),
                  let target = self.workspaces.first(where: { $0.sessions.contains(where: { $0 === neighbor }) }),
                  let index = target.sessions.firstIndex(where: { $0 === neighbor }),
                  source.moveSession(session, to: target, at: index + (after ? 1 : 0)) else { return false }
            self.reloadSidebar()
            self.onChange?()
            return true
        }
        topTabs.onNewTab = { [weak self] in self?.newSession() }
        topTabs.onSelect = { [weak self] session in self?.selectTab(session) }
        topTabs.onClose = { [weak self] session in self?.closeTab(session) }
        topTabs.makeMenu = { [weak self] session in
            let menu = NSMenu()
            self?.addSessionCommands(to: menu, for: session)
            return menu
        }
        backdrop.material = .underWindowBackground; backdrop.blendingMode = .behindWindow; backdrop.state = .active
        canvas.addSubview(backdrop); canvas.addSubview(content); canvas.addSubview(sidebarContainer)
        canvas.addSubview(sidebarDivider)
        sidebarDivider.onResize = { [weak self] delta in
            guard let self else { return }
            self.preferredSidebarWidth = self.clampedSidebarWidth(self.sidebar.bounds.width + delta)
            self.layoutInterface()
        }
        sidebarDivider.onFinishResize = { [weak self] in
            guard let self else { return }
            Settings.defaults.set(Double(self.preferredSidebarWidth), forKey: "sidebarWidth")
        }
        sidebarContainer.addSubview(sidebar)
        content.wantsLayer = true
        content.layer?.cornerRadius = 14
        content.layer?.cornerCurve = .continuous
        content.layer?.masksToBounds = true
        content.addSubview(terminalHost); content.addSubview(statusLabel)
        statusLabel.textColor = .tertiaryLabelColor
        statusLabel.lineBreakMode = .byTruncatingTail
        buildLeadingControls()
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
        table.intercellSpacing = NSSize(width: 0, height: 4)
        table.draggingDestinationFeedbackStyle = .gap
        table.style = .plain; table.focusRingType = .none
        table.dataSource = self; table.delegate = self
        table.registerForDraggedTypes([sessionDragType])
        table.setDraggingSourceOperationMask(.move, forLocal: true)
        table.setDraggingSourceOperationMask([], forLocal: false)
        table.setAccessibilityLabel("Terminal sessions")
        let menu = NSMenu(); menu.delegate = self; table.menu = menu
        scroll.documentView = table; scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.automaticallyAdjustsContentInsets = false
        scroll.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: 54, right: 0)
        scroll.scrollerInsets = NSEdgeInsets(top: 0, left: 0, bottom: 52, right: 0)
        scroll.wantsLayer = true
        scrollMaskLayer.isGeometryFlipped = scroll.layer?.isGeometryFlipped ?? scroll.isFlipped
        scrollMaskLayer.colors = [
            NSColor.black.cgColor,
            NSColor.black.cgColor,
            NSColor.black.withAlphaComponent(0.75).cgColor,
            NSColor.black.withAlphaComponent(0.25).cgColor,
            NSColor.clear.cgColor
        ]
        scrollMaskLayer.startPoint = CGPoint(x: 0.5, y: 1.0)
        scrollMaskLayer.endPoint = CGPoint(x: 0.5, y: 0.0)
        scroll.layer?.mask = scrollMaskLayer
        scroll.contentView.postsBoundsChangedNotifications = true
        sidebar.addSubview(scroll)

        footerBlur.material = .hudWindow
        footerBlur.blendingMode = .withinWindow
        footerBlur.state = .active
        footerBlur.maskImage = makeFooterFadeMask(height: footerBlurHeight)
        sidebar.addSubview(footerBlur)

        sidebar.addSubview(settingsButton)
        settingsButton.target = self

        canvas.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(layoutInterface), name: NSView.frameDidChangeNotification, object: canvas)
        NotificationCenter.default.addObserver(self, selector: #selector(syncSidebarHover), name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        if let window {
            NotificationCenter.default.addObserver(self, selector: #selector(syncSidebarHover), name: NSWindow.didResignKeyNotification, object: window)
        }
        canvas.onAppearanceChange = { [weak self] in self?.applyTheme() }
        layoutInterface()
    }

    private func buildLeadingControls() {
        leadingGlassBar.translatesAutoresizingMaskIntoConstraints = false
        let buttonHost = FlippedView(frame: leadingGlassBar.bounds)
        buttonHost.autoresizingMask = [.width, .height]
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView(frame: leadingGlassBar.bounds)
            glass.style = .regular
            glass.cornerRadius = 18
            glass.tintColor = nil
            glass.autoresizingMask = [.width, .height]
            glass.contentView = buttonHost
            leadingGlassBar.addSubview(glass)
            leadingGlassEffect = glass
        } else {
            let vfx = NSVisualEffectView(frame: leadingGlassBar.bounds)
            vfx.material = .hudWindow
            vfx.blendingMode = .withinWindow
            vfx.state = .active
            vfx.wantsLayer = true
            vfx.layer?.cornerRadius = 18
            vfx.layer?.masksToBounds = true
            vfx.autoresizingMask = [.width, .height]
            leadingGlassBar.addSubview(vfx)
            leadingGlassBar.addSubview(buttonHost)
            leadingGlassEffect = vfx
        }
        let specs: [(symbol: String, help: String, action: Selector)] = [
            ("sidebar.left", "Toggle sidebar (⌘B)", #selector(toggleSidebar)),
            ("folder.badge.plus", "Open workspace (⌘O)", #selector(openWorkspace)),
            ("plus", "New session (⌘T)", #selector(newSession))
        ]
        for (index, spec) in specs.enumerated() {
            let button = ToolbarIconButton(symbol: spec.symbol, help: spec.help, target: self, action: spec.action)
            button.frame = NSRect(x: 4 + CGFloat(index) * 40, y: 4, width: 36, height: 28)
            button.updateHighlight()
            buttonHost.addSubview(button)
            leadingButtons.append(button)
        }
        NSLayoutConstraint.activate([
            leadingGlassBar.widthAnchor.constraint(equalToConstant: 124),
            leadingGlassBar.heightAnchor.constraint(equalToConstant: 36)
        ])
    }

    private let sidebarInset: CGFloat = 10
    private let sidebarGap: CGFloat = 4

    private func clampedSidebarWidth(_ width: CGFloat) -> CGFloat {
        let maximum = min(440, canvas.bounds.width - 2 * sidebarInset - sidebarGap - 300)
        return max(160, min(width, maximum))
    }

    @objc func layoutInterface() {
        let bounds = canvas.bounds
        let sidebarWidth = clampedSidebarWidth(preferredSidebarWidth)
        let bodyTop = max(46, window.map { canvas.convert($0.contentLayoutRect, from: nil).minY } ?? 52)
        backdrop.frame = bounds
        sidebarContainer.isHidden = !sidebarVisible
        sidebarDivider.isHidden = !sidebarVisible
        sidebarContainer.frame = NSRect(x: sidebarInset, y: sidebarInset, width: sidebarWidth, height: max(0, bounds.height - sidebarInset * 2))
        sidebar.frame = sidebarContainer.bounds
        let contentX = sidebarVisible ? (sidebarContainer.frame.maxX + sidebarGap) : sidebarInset
        content.frame = NSRect(
            x: contentX,
            y: bodyTop + 2,
            width: max(120, bounds.width - contentX - sidebarInset),
            height: max(40, bounds.height - (bodyTop + 2) - sidebarInset)
        )
        sidebarDivider.frame = NSRect(x: sidebarContainer.frame.maxX, y: content.frame.minY,
                                      width: sidebarGap, height: content.frame.height)
        terminalHost.frame = NSRect(x: 0, y: 0, width: content.bounds.width, height: max(40, content.bounds.height - 28))
        statusLabel.frame = NSRect(x: 18, y: content.bounds.height - 22, width: max(40, content.bounds.width - 36), height: 16)

        let scrollTop = max(44, bodyTop - sidebarInset + 6)
        scroll.frame = NSRect(x: 0, y: scrollTop, width: max(80, sidebar.bounds.width), height: max(0, sidebar.bounds.height - scrollTop - 6))
        table.tableColumns.first?.width = max(80, scroll.contentSize.width)

        let fadeHeight: CGFloat = 14
        let scrollHeight = max(1, scroll.bounds.height)
        let fadeStart = max(0, (scrollHeight - fadeHeight) / scrollHeight)
        let mid1 = fadeStart + (1 - fadeStart) * 0.25
        let mid2 = fadeStart + (1 - fadeStart) * 0.60
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        scrollMaskLayer.frame = scroll.bounds
        scrollMaskLayer.locations = [
            0.0,
            NSNumber(value: fadeStart),
            NSNumber(value: mid1),
            NSNumber(value: mid2),
            1.0
        ]
        CATransaction.commit()

        footerBlur.frame = NSRect(x: 0, y: max(0, sidebar.bounds.height - footerBlurHeight), width: sidebar.bounds.width, height: footerBlurHeight)

        let footerY = sidebar.bounds.height - 46
        settingsButton.frame = NSRect(x: 12, y: footerY, width: 36, height: 36)
        if let displayed = terminalHost.subviews.first { displayed.frame = terminalHost.bounds }
        updateHeaderConstraints()
    }
    private func updateHeaderConstraints() {
        let width = canvas.bounds.width
        guard width > 0 else { return }
        let leadingEnd: CGFloat = showsTopTabs ? 98 : 222
        let leftBoundary: CGFloat = !showsTopTabs && sidebarVisible ? (content.frame.minX + 8) : leadingEnd
        let rightBoundary: CGFloat = width - 116
        let toolbarMid: CGFloat = (leadingEnd + rightBoundary) / 2
        let maxHalf = max(60, min(toolbarMid - leftBoundary, rightBoundary - toolbarMid))
        let allowedHeaderWidth = max(120, min(showsTopTabs ? 760 : 360, floor(maxHalf * 2)))
        sessionMaxWidthConstraint?.constant = allowedHeaderWidth
        topTabsWidthConstraint?.constant = allowedHeaderWidth
        topTabsWidthConstraint?.isActive = showsTopTabs
        sessionHeaderHeightConstraint?.constant = showsTopTabs ? 36 : 30
        topTabs.isHidden = !showsTopTabs
        titleLabel.isHidden = showsTopTabs
        sessionHeader.needsLayout = true
    }
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [ToolbarID.leadingControls, ToolbarID.session, ToolbarID.find, ToolbarID.split, .space, .flexibleSpace]
    }
    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        if showsTopTabs {
            return [ToolbarID.session, .flexibleSpace, ToolbarID.find, .space, ToolbarID.split]
        }
        return [ToolbarID.leadingControls, .flexibleSpace, ToolbarID.session, .flexibleSpace, ToolbarID.find, .space, ToolbarID.split]
    }
    private func makeSymbolToolbarItem(_ identifier: NSToolbarItem.Identifier, symbol: String, label: String, help: String, action: Selector) -> NSToolbarItem {
        let item = NSToolbarItem(itemIdentifier: identifier)
        item.image = configuredSymbol(symbol, pointSize: 13.5, weight: .medium, description: help)
        item.label = label
        item.toolTip = help
        item.target = self
        item.action = action
        item.isBordered = true
        return item
    }
    private func makeSplitToolbarItem() -> NSMenuToolbarItem {
        let menu = NSMenu()
        let directions: [(title: String, symbol: String, action: Selector, modifiers: NSEvent.ModifierFlags)] = [
            ("Split Right", "rectangle.split.2x1", #selector(splitRight), [.command]),
            ("Split Down", "rectangle.split.1x2", #selector(splitDown), [.command, .shift])
        ]
        for direction in directions {
            let entry = menu.addItem(withTitle: direction.title, action: direction.action, keyEquivalent: "d")
            entry.target = self
            entry.keyEquivalentModifierMask = direction.modifiers
            entry.image = configuredSymbol(direction.symbol)
        }

        let item = NSMenuToolbarItem(itemIdentifier: ToolbarID.split)
        item.menu = menu
        item.image = configuredSymbol("rectangle.split.2x1", description: "Split Pane")
        item.label = "Split Pane"
        item.toolTip = "Split the active pane right or down"
        item.isBordered = true
        return item
    }
    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        if identifier == ToolbarID.leadingControls {
            let item = NSToolbarItem(itemIdentifier: identifier)
            item.view = leadingGlassBar
            item.label = "Controls"
            item.visibilityPriority = .high
            item.isBordered = false
            return item
        }
        let item = NSToolbarItem(itemIdentifier: identifier)
        if identifier == ToolbarID.session {
            titleLabel.alignment = .center
            titleLabel.lineBreakMode = .byTruncatingMiddle
            titleLabel.translatesAutoresizingMaskIntoConstraints = false

            sessionHeader.translatesAutoresizingMaskIntoConstraints = false
            sessionHeader.addSubview(titleLabel)
            topTabs.translatesAutoresizingMaskIntoConstraints = false
            sessionHeader.addSubview(topTabs)
            let maxHeaderWidth = sessionHeader.widthAnchor.constraint(lessThanOrEqualToConstant: 360)
            let headerHeight = sessionHeader.heightAnchor.constraint(equalToConstant: 30)
            sessionMaxWidthConstraint = maxHeaderWidth
            topTabsWidthConstraint = sessionHeader.widthAnchor.constraint(equalToConstant: 360)
            sessionHeaderHeightConstraint = headerHeight
            NSLayoutConstraint.activate([
                titleLabel.leadingAnchor.constraint(equalTo: sessionHeader.leadingAnchor, constant: 8),
                titleLabel.trailingAnchor.constraint(equalTo: sessionHeader.trailingAnchor, constant: -8),
                titleLabel.centerYAnchor.constraint(equalTo: sessionHeader.centerYAnchor),
                sessionHeader.widthAnchor.constraint(greaterThanOrEqualToConstant: 90),
                maxHeaderWidth, headerHeight,
                topTabs.leadingAnchor.constraint(equalTo: sessionHeader.leadingAnchor, constant: 10),
                topTabs.trailingAnchor.constraint(equalTo: sessionHeader.trailingAnchor),
                topTabs.topAnchor.constraint(equalTo: sessionHeader.topAnchor),
                topTabs.bottomAnchor.constraint(equalTo: sessionHeader.bottomAnchor)
            ])
            updateHeaderConstraints()
            item.view = sessionHeader
            item.label = "Session"
            item.visibilityPriority = .high
            item.isBordered = false
            return item
        }

        switch identifier {
        case ToolbarID.find:
            return makeSymbolToolbarItem(identifier, symbol: "magnifyingglass", label: "Find", help: "Find (⌘F)", action: #selector(find))
        case ToolbarID.split:
            return makeSplitToolbarItem()
        default:
            return nil
        }
    }
    func windowDidResize(_ notification: Notification) { layoutInterface() }
    func windowDidBecomeKey(_ notification: Notification) { focusTerminal(); syncSidebarHover() }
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

    @objc private func syncSidebarHover() {
        var hoveredRow = -1
        if let window, window.isKeyWindow, sidebarVisible, draggingRow == nil {
            let windowPoint = window.mouseLocationOutsideOfEventStream
            let clipPoint = scroll.contentView.convert(windowPoint, from: nil)
            if scroll.contentView.bounds.contains(clipPoint),
               window.contentView?.hitTest(windowPoint)?.isDescendant(of: table) == true {
                let row = table.row(at: table.convert(windowPoint, from: nil))
                if row >= 0, rows.indices.contains(row), case .session = rows[row] {
                    hoveredRow = row
                }
            }
        }
        table.enumerateAvailableRowViews { rowView, row in
            let isHovered = (row == hoveredRow)
            (rowView as? SelectionRow)?.setHovered(isHovered)
            if let cell = rowView.view(atColumn: 0) as? SessionRowView {
                cell.setHovered(isHovered)
            }
        }
    }

    private func wire(_ session: TerminalSession) {
        for pane in session.panes { wire(pane, session: session) }
    }
    private func wire(_ pane: TerminalPane, session: TerminalSession) {
        pane.surfaceChanged = { [weak self, weak session] in
            guard let self, let session, self.selected === session else { return }
            self.styleTerminalSurface()
        }
        pane.focused = { [weak self, weak session, weak pane] in
            guard let self, let session, let pane else { return }
            session.activePane = pane
            self.updateSessionRow(for: session)
            self.updateHeader()
        }
        pane.changed = { [weak self, weak session, weak pane] in
            guard let self, let session, let pane, session.activePane === pane else { return }
            self.updateSessionRow(for: session)
            if self.selected === session { self.updateHeader() }
        }
    }
    private func updateSessionRow(for session: TerminalSession) {
        if showsTopTabs { topTabs.update(session) }
        guard sidebarVisible else { return }
        guard let row = rows.firstIndex(where: { if case .session(_, let tab) = $0 { return tab === session }; return false }),
              let cell = table.view(atColumn: 0, row: row, makeIfNecessary: false) as? SessionRowView else { return }
        let isCurrent = session === selected
        let symbol = sessionSymbol(for: session)
        let tint = iconTint(symbol: symbol, selected: isCurrent)
        cell.configure(name: session.name, directory: session.activePane.directory, selected: isCurrent, symbol: symbol, tint: tint)
    }
    private func reloadSidebar() {
        updatingSidebar = true
        rows = workspaces.flatMap { workspace in [SidebarRow.group(workspace)] + workspace.sessions.map { .session(workspace, $0) } }
        table.reloadData()
        updatingSidebar = false
        if showsTopTabs, let selected { topTabs.reload(sessions, selected: selected) }
        updateSidebarSelection()
        syncSidebarHover()
    }
    private func updateSidebarSelection() {
        if showsTopTabs, let selected { topTabs.select(selected) }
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
            let isCurrent = session === selected
            let symbol = sessionSymbol(for: session)
            cell.updateAppearance(selected: isCurrent, symbol: symbol, tint: iconTint(symbol: symbol, selected: isCurrent))
        }
    }
    private func showSelected() {
        guard let selected else { return }
        let showsSeparatePanes = selected.panes.count > 1 && !selected.zoomed
        styleTerminalSurface()
        for pane in selected.panes { pane.setIndependentSurface(showsSeparatePanes) }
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
        updateSessionRow(for: selected)
        updateHeader()
        DispatchQueue.main.async { [weak self] in self?.focusTerminal() }
    }
    func focusTerminal() { window?.makeFirstResponder(selected?.activePane.terminal) }
    private func updateHeader() {
        guard let selected else { return }
        let name = selected.name
        if lastHeaderTitle != name {
            lastHeaderTitle = name
            titleLabel.stringValue = name
            window?.title = name
            updateHeaderConstraints()
        }
        let directory = activePane.directory
        if lastHeaderDirectory != directory {
            lastHeaderDirectory = directory
            titleLabel.toolTip = abbreviatedPath(directory)
            window?.representedURL = URL(fileURLWithPath: directory)
        }
        let dimensions = activePane.terminal.terminalDimensions
        let shell = URL(fileURLWithPath: Settings.shell).lastPathComponent
        let position = selected.panes.firstIndex(where: { $0 === activePane }).map { $0 + 1 } ?? 1
        let split = selected.panes.count > 1 ? "   ·   Pane \(position) of \(selected.panes.count)\(selected.zoomed ? " · Focused" : "")" : ""
        let status = "\(activePane.exited ? "Shell ended" : shell)   ·   \(dimensions.cols) × \(dimensions.rows)\(split)"
        if lastHeaderStatus != status {
            lastHeaderStatus = status
            statusLabel.stringValue = status
        }
    }
    private func styleTerminalSurface() {
        guard let selected else { return }
        let separatePanes = selected.panes.count > 1 && !selected.zoomed
        let background = separatePanes ? nil : selected.activePane.fullscreenBackground
        content.layer?.backgroundColor = separatePanes ? nil : (background ?? Palette.terminalSurface).cgColor
        content.layer?.borderColor = separatePanes ? nil : Palette.terminalOutline.cgColor
        content.layer?.borderWidth = separatePanes ? 0 : 0.5
        if let background = background?.usingColorSpace(.sRGB) {
            func linear(_ component: CGFloat) -> CGFloat {
                component <= 0.04045 ? component / 12.92 : pow((component + 0.055) / 1.055, 2.4)
            }
            let luminance = 0.2126 * linear(background.redComponent)
                + 0.7152 * linear(background.greenComponent) + 0.0722 * linear(background.blueComponent)
            statusLabel.textColor = luminance > 0.179 ? .black : .white
        } else {
            statusLabel.textColor = Palette.ink.withAlphaComponent(Palette.dark ? 0.55 : 0.76)
        }
    }
    private func refresh() {
        guard window?.occlusionState.contains(.visible) == true else { return }
        let previousDirectory = activePane.directory
        activePane.refreshDirectory()
        if sidebarVisible, showsTopTabs {
            var symbols: [UUID: SessionSymbol] = [:]
            topTabs.refreshVisibleTabs { session in
                let symbol = sessionSymbol(for: session)
                symbols[session.id] = symbol
                return symbol
            }
            refreshSidebarActivity(reusing: symbols)
        } else if showsTopTabs {
            topTabs.refreshVisibleTabs()
        } else if sidebarVisible {
            refreshSidebarActivity()
        }
        if previousDirectory != activePane.directory { onChange?() }
    }

    private func refreshSidebarActivity(reusing symbols: [UUID: SessionSymbol] = [:]) {
        let visible = table.rows(in: table.visibleRect)
        guard visible.location != NSNotFound else { return }
        for row in visible.location..<NSMaxRange(visible) where rows.indices.contains(row) {
            guard case .session(_, let session) = rows[row], session.activePane.started,
                  let cell = table.view(atColumn: 0, row: row, makeIfNecessary: false) as? SessionRowView else { continue }
            let selected = session === self.selected
            let symbol = symbols[session.id] ?? sessionSymbol(for: session)
            cell.updateAppearance(selected: selected, symbol: symbol, tint: iconTint(symbol: symbol, selected: selected))
        }
    }

    func applySettings() {
        let topTabsEnabled = Settings.defaults.bool(forKey: "topTabs")
        if showsTopTabs != topTabsEnabled {
            showsTopTabs = topTabsEnabled
            if let toolbar = window?.toolbar {
                if showsTopTabs {
                    if toolbar.items.first?.itemIdentifier == ToolbarID.leadingControls {
                        toolbar.removeItem(at: 0)
                        if toolbar.items.first?.itemIdentifier == .flexibleSpace { toolbar.removeItem(at: 0) }
                    }
                } else {
                    toolbar.insertItem(withItemIdentifier: ToolbarID.leadingControls, at: 0)
                    toolbar.insertItem(withItemIdentifier: .flexibleSpace, at: 1)
                }
            }
            if !showsTopTabs { topTabs.clear() }
            layoutInterface()
        }
        NSApp.appearance = Settings.appearance
        applyTheme()
    }
    private func applyTheme() {
        let appearance = NSAppearance(named: Palette.dark ? .darkAqua : .aqua)
        window?.appearance = Settings.appearance
        backdrop.appearance = appearance
        backdrop.material = .underWindowBackground
        styleTerminalSurface()
        sidebar.appearance = appearance
        sidebarContainer.appearance = appearance
        footerBlur.appearance = appearance
        leadingGlassBar.appearance = appearance
        leadingGlassEffect?.appearance = appearance
        leadingButtons.forEach { $0.updateHighlight() }
        titleLabel.textColor = Palette.ink
        settingsButton.contentTintColor = Palette.ink.withAlphaComponent(0.85)
        sessions.flatMap(\.panes).forEach { $0.applySettings() }
        reloadSidebar(); updateHeader()
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }
    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        guard rows.indices.contains(row) else { return 36 }
        if case .group = rows[row] { return row == 0 ? 24 : 38 }
        return 36
    }
    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        if case .session = rows[row] { return true }; return false
    }
    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        guard rows.indices.contains(row) else { return GroupRow() }
        if case .group = rows[row] { return GroupRow() }
        return SelectionRow(tableView: tableView)
    }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        switch rows[row] {
        case .group(let workspace):
            let cell = tableView.makeView(withIdentifier: .init("workspace"), owner: self) as? WorkspaceRowView ?? WorkspaceRowView()
            cell.configure(name: workspace.name, count: workspace.sessions.count, topInset: row == 0 ? 0 : 12)
            return cell
        case .session(_, let session):
            let cell = tableView.makeView(withIdentifier: .init("session"), owner: self) as? SessionRowView ?? SessionRowView()
            let isCurrent = session === selected
            let symbol = sessionSymbol(for: session)
            cell.configure(name: session.name, directory: session.activePane.directory, selected: isCurrent, symbol: symbol, tint: iconTint(symbol: symbol, selected: isCurrent)) { [weak self, weak session] in
                if let session { self?.closeTab(session) }
            }
            return cell
        }
    }
    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !updatingSidebar else { return }
        let row = table.selectedRow
        guard row >= 0, row < rows.count, case .session(_, let session) = rows[row], session !== selected else { return }
        selectTab(session)
    }
    private func selectTab(_ session: TerminalSession) {
        guard session !== selected else { focusTerminal(); return }
        unzoom(); selected = session; updateSidebarSelection(); showSelected(); onChange?()
    }

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        guard rows.indices.contains(row), case .session(_, let session) = rows[row] else { return nil }
        let item = NSPasteboardItem()
        item.setString(session.id.uuidString, forType: sessionDragType)
        return item
    }
    func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession,
                   willBeginAt screenPoint: NSPoint, forRowIndexes rowIndexes: IndexSet) {
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        session.animatesToStartingPositionsOnCancelOrFail = !reduceMotion
        session.draggingFormation = .none
        guard let row = rowIndexes.first, rows.indices.contains(row),
              case .session(_, let tab) = rows[row] else { return }
        draggingRow = row
        if let rowView = tableView.rowView(atRow: row, makeIfNecessary: false) {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = reduceMotion ? 0 : 0.10
                rowView.animator().alphaValue = 0.30
            }
        }
        let rowRect = tableView.rect(ofRow: row)
        let rightInset = 1 + tableView.sidebarScrollerRightPad
        let pillFrame = NSRect(
            x: rowRect.minX + 1,
            y: rowRect.minY + 3,
            width: max(120, rowRect.width - 1 - rightInset),
            height: max(28, rowRect.height - 6)
        )
        let image = tabDragImage(for: tab, size: pillFrame.size, selected: tab === selected)
        guard let window = tableView.window else { return }
        let screenFrame = window.convertToScreen(tableView.convert(pillFrame, to: nil))
        // AppKit can start the drag after the pointer has left the row.
        // Keep the preview centered vertically on the pointer in screen coordinates.
        let grabX = min(max(0, screenPoint.x - screenFrame.minX), screenFrame.width)
        let anchoredFrame = NSRect(x: screenPoint.x - grabX, y: screenPoint.y - screenFrame.height / 2,
                                   width: screenFrame.width, height: screenFrame.height)
        session.enumerateDraggingItems(options: [], for: nil, classes: [NSPasteboardItem.self], searchOptions: [:]) { item, _, _ in
            item.setDraggingFrame(anchoredFrame, contents: image)
        }
    }
    func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession,
                   endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        if let row = draggingRow, row < tableView.numberOfRows,
           let rowView = tableView.rowView(atRow: row, makeIfNecessary: false) {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.12
                rowView.animator().alphaValue = 1.0
            }
        }
        draggingRow = nil
        syncSidebarHover()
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
        guard let (source, session) = draggedSession(info),
              let (target, index) = dropTarget(row: row, operation: operation),
              let oldRow = rows.firstIndex(where: { if case .session(_, let tab) = $0 { return tab === session }; return false }),
              source.moveSession(session, to: target, at: index) else { return false }

        let newRows: [SidebarRow] = workspaces.flatMap { workspace in
            [SidebarRow.group(workspace)] + workspace.sessions.map { .session(workspace, $0) }
        }
        guard let newRow = newRows.firstIndex(where: { if case .session(_, let tab) = $0 { return tab === session }; return false }) else {
            reloadSidebar(); onChange?()
            return true
        }

        rows = newRows
        updatingSidebar = true
        NSAnimationContext.runAnimationGroup { context in
            context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.16
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            if oldRow != newRow {
                tableView.beginUpdates()
                tableView.moveRow(at: oldRow, to: newRow)
                tableView.endUpdates()
            }
            if let rowView = tableView.rowView(atRow: newRow, makeIfNecessary: false) {
                rowView.animator().alphaValue = 1.0
            }
        }
        for (rowIndex, item) in rows.enumerated() {
            if case .group(let workspace) = item,
               let cell = tableView.view(atColumn: 0, row: rowIndex, makeIfNecessary: false) as? WorkspaceRowView {
                cell.configure(name: workspace.name, count: workspace.sessions.count, topInset: rowIndex == 0 ? 0 : 12)
            }
        }
        draggingRow = nil
        updatingSidebar = false
        if showsTopTabs, let selected { topTabs.reload(sessions, selected: selected) }
        updateSidebarSelection()
        syncSidebarHover()
        onChange?()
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
    @objc func toggleSidebar() {
        if showsTopTabs { topModeSidebarVisible.toggle() }
        else { sidebarModeSidebarVisible.toggle() }
        layoutInterface()
        if sidebarVisible { updateSidebarSelection() }
    }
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
                    activePane.removeFromSuperview()
                    activePane.frame = child.frame
                    child.removeFromSuperview()
                    split.insertArrangedSubview(activePane, at: index)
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
        let wasSelected = selected === session
        var closesWindow = false
        if wasSelected {
            let ordered = sessions
            guard let index = ordered.firstIndex(where: { $0 === session }) else { return }
            unzoom()
            closesWindow = ordered.count == 1
            if !closesWindow { selected = ordered[index > 0 ? index - 1 : 1] }
        }
        session.stop()
        workspace.sessions.removeAll { $0 === session }
        if closesWindow { allowClose = true; window?.performClose(nil); return }
        reloadSidebar()
        if wasSelected { showSelected() }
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
            addSessionCommands(to: menu, for: session)
        case .group(let workspace):
            let item = menu.addItem(withTitle: "New Session Here", action: #selector(newContextSession(_:)), keyEquivalent: "")
            item.target = self; item.representedObject = workspace
            let rename = menu.addItem(withTitle: "Rename Workspace…", action: #selector(renameContextWorkspace(_:)), keyEquivalent: "")
            rename.target = self; rename.representedObject = workspace
            let remove = menu.addItem(withTitle: "Close Workspace", action: #selector(closeContextWorkspace(_:)), keyEquivalent: "")
            remove.target = self; remove.representedObject = workspace
        }
    }
    private func addSessionCommands(to menu: NSMenu, for session: TerminalSession) {
        for (title, action) in [("Rename Session…", #selector(renameContextSession(_:))), ("Close Session", #selector(closeContextSession(_:)))] {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
            item.representedObject = session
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
        if let session = sender.representedObject as? TerminalSession { closeTab(session) }
    }
    private func closeTab(_ session: TerminalSession) {
        guard confirmClose(panes: session.panes) else { return }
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
