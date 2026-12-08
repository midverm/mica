import AppKit
import Darwin
import SwiftTerm

let isMemoryTest = CommandLine.arguments.contains("--memory-test")
let isSmokeTest = CommandLine.arguments.contains("--smoke-test") || isMemoryTest

enum Settings {
    static let defaults: UserDefaults = isSmokeTest ? UserDefaults(suiteName: "app.mica.smoke")! : .standard
    static func register() {
        defaults.register(defaults: ["fontSize": 14.0, "fontName": "System Mono", "theme": "Dark",
                                    "scrollback": 10000, "optionMeta": true, "restore": true, "gpu": true,
                                    "sidebarWidth": 250.0])
    }
    static var fontSize: CGFloat { CGFloat(defaults.double(forKey: "fontSize")) }
    static var font: NSFont { NSFont(name: defaults.string(forKey: "fontName") ?? "System Mono", size: fontSize)
        ?? .monospacedSystemFont(ofSize: fontSize, weight: .regular) }
    static var shell: String {
        if let configured = defaults.string(forKey: "shell"), !configured.isEmpty { return configured }
        return getpwuid(getuid()).flatMap { $0.pointee.pw_shell }.map { String(cString: $0) } ?? "/bin/zsh"
    }
    static var appearance: NSAppearance? {
        switch defaults.string(forKey: "theme") {
        case "Light": return NSAppearance(named: .aqua)
        case "Dark": return NSAppearance(named: .darkAqua)
        default: return nil
        }
    }
}

extension NSColor {
    convenience init(hex: Int) {
        self.init(srgbRed: CGFloat((hex >> 16) & 255) / 255,
                  green: CGFloat((hex >> 8) & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
    }
}

enum Palette {
    static var dark: Bool { NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }
    static var surface: NSColor { NSColor(hex: dark ? 0x16191e : 0xffffff) }
    static var terminalSurface: NSColor { surface.withAlphaComponent(dark ? 0.72 : 0.94) }
    static var terminalOutline: NSColor { (dark ? NSColor.white : NSColor.black).withAlphaComponent(0.08) }
    static var ink: NSColor { NSColor(hex: dark ? 0xe1e5eb : 0x181b20) }
    static var accent: NSColor { NSColor(hex: dark ? 0xa8c9bd : 0x2f6d5a) }
    static var ansi: [SwiftTerm.Color] {
        let colors = dark
            ? [0x252a30, 0xe88a83, 0x99c18d, 0xe5c07b, 0x8cace3, 0xc49bce, 0x82c7c1, 0xdce0e5,
               0x707880, 0xf2a39a, 0xb6dca6, 0xf4d99e, 0xa9c5ee, 0xdab5e1, 0xa4ded8, 0xf5f5f0]
            : [0x181b20, 0xb13f3a, 0x2f6b3a, 0x8c5910, 0x2b5496, 0x833c91, 0x1e7177, 0x5c636e,
               0x686f79, 0xc44e45, 0x397745, 0x9a6516, 0x3a64a6, 0x984ca3, 0x258087, 0x454c56]
        return colors.map { SwiftTerm.Color(red: UInt16(($0 >> 16) & 255) * 257,
                                            green: UInt16(($0 >> 8) & 255) * 257,
                                            blue: UInt16($0 & 255) * 257) }
    }
}

func label(_ text: String = "", size: CGFloat = 13, weight: NSFont.Weight = .regular) -> NSTextField {
    let field = NSTextField(labelWithString: text)
    field.font = .systemFont(ofSize: size, weight: weight)
    field.lineBreakMode = .byTruncatingMiddle
    field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    return field
}

func symbolButton(_ symbol: String, help: String, target: AnyObject?, action: Selector) -> NSButton {
    let image = NSImage(systemSymbolName: symbol, accessibilityDescription: help)!
    let button = NSButton(image: image, target: target, action: action)
    button.bezelStyle = .accessoryBarAction
    button.isBordered = false
    button.contentTintColor = .secondaryLabelColor
    button.toolTip = help
    button.setAccessibilityLabel(help)
    return button
}

func glassButton(_ symbol: String, title: String? = nil, help: String, circle: Bool = false, target: AnyObject?, action: Selector) -> NSButton {
    let base = NSImage(systemSymbolName: symbol, accessibilityDescription: help)!
    let image = base.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 12.5, weight: .medium)) ?? base
    let button: NSButton
    if let title, !title.isEmpty {
        button = NSButton(title: title, image: image, target: target, action: action)
        button.imagePosition = .imageLeading
        button.imageHugsTitle = true
        button.font = .systemFont(ofSize: 12, weight: .medium)
    } else {
        button = NSButton(image: image, target: target, action: action)
        button.title = ""
        button.imagePosition = .imageOnly
    }
    if #available(macOS 26.0, *) {
        button.bezelStyle = .glass
        button.borderShape = circle ? .circle : .capsule
        button.isBordered = true
        button.controlSize = .regular
    } else {
        button.bezelStyle = .accessoryBarAction
        button.isBordered = true
    }
    button.lineBreakMode = .byTruncatingTail
    button.toolTip = help
    button.setAccessibilityLabel(help)
    return button
}

class FlippedView: NSView {
    var onAppearanceChange: (() -> Void)?
    override var isFlipped: Bool { true }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance(); onAppearanceChange?()
    }
}

final class TerminalNSWindow: NSWindow {
    override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
        let result = super.makeFirstResponder(responder)
        if result, let terminal = responder as? ShellView { terminal.onFocus?() }
        return result
    }

    override func sendEvent(_ event: NSEvent) {
        let isDoubleClickInTopArea = event.type == .leftMouseUp
            && event.clickCount == 2
            && event.locationInWindow.y >= contentLayoutRect.maxY
        let wasZoomed = isZoomed
        let wasMiniaturized = isMiniaturized
        super.sendEvent(event)
        guard isDoubleClickInTopArea, isZoomed == wasZoomed, isMiniaturized == wasMiniaturized,
              let hit = contentView?.superview?.hitTest(event.locationInWindow),
              !isInteractiveControl(hit) else { return }
        switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") {
        case "Minimize":
            performMiniaturize(nil)
        case "None":
            break
        default:
            performZoom(nil)
        }
    }

    private func isInteractiveControl(_ view: NSView) -> Bool {
        var current: NSView? = view
        while let node = current {
            if node is NSTableRowView { return true }
            if node is NSButton { return true }
            if let field = node as? NSTextField {
                if field.isEditable || field.isSelectable { return true }
            } else if node is NSControl {
                return true
            }
            current = node.superview
        }
        return false
    }
}

let userHomePath = FileManager.default.homeDirectoryForCurrentUser.path

func validDirectory(_ path: String) -> String {
    var directory: ObjCBool = false
    return FileManager.default.fileExists(atPath: path, isDirectory: &directory) && directory.boolValue
        ? path : userHomePath
}

func abbreviatedPath(_ path: String) -> String {
    if path == userHomePath { return "~" }
    return path.hasPrefix(userHomePath + "/") ? "~" + path.dropFirst(userHomePath.count) : path
}

// Read the shell's directory directly: no shell hooks, subprocesses, or edits to dotfiles.
func processDirectory(_ pid: pid_t) -> String? {
    guard pid > 0 else { return nil }
    var info = proc_vnodepathinfo()
    let size = MemoryLayout<proc_vnodepathinfo>.size
    guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, Int32(size)) == size else { return nil }
    return withUnsafePointer(to: &info.pvi_cdir.vip_path) {
        $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) }
    }
}

func childProcesses(_ pid: pid_t) -> [pid_t] {
    guard pid > 0 else { return [] }
    let required = proc_listchildpids(pid, nil, 0)
    guard required > 0 else { return [] }
    // libproc takes bytes but returns a count of PIDs (unlike proc_listpids).
    var ids = [pid_t](repeating: 0, count: Int(required) + 16)
    let count = ids.withUnsafeMutableBytes { proc_listchildpids(pid, $0.baseAddress, Int32($0.count)) }
    return ids.prefix(max(0, Int(count))).filter { $0 > 0 }
}

func foregroundProcessName(for shellPid: pid_t, childFD: Int32) -> String? {
    guard shellPid > 0, childFD >= 0 else { return nil }
    let shellGroup = getpgid(shellPid)
    let group = tcgetpgrp(childFD)
    guard group > 0, group != shellPid, group != shellGroup else { return nil }
    var targetPid = group
    return withUnsafeTemporaryAllocation(of: CChar.self, capacity: 128) { buffer in
        guard let base = buffer.baseAddress else { return nil }
        if proc_name(targetPid, base, UInt32(buffer.count)) <= 0 {
            guard let match = childProcesses(shellPid).first(where: { getpgid($0) == group }) else { return nil }
            targetPid = match
            guard proc_name(targetPid, base, UInt32(buffer.count)) > 0 else { return nil }
        }
        return String(cString: base)
    }
}

struct SavedSession: Codable { var name: String?; var directory: String }
struct SavedWorkspace: Codable { var name: String; var directory: String; var sessions: [SavedSession] }

@MainActor
final class Workspace {
    let id = UUID()
    var name: String
    var directory: String
    var sessions: [TerminalSession] = []
    init(name: String, directory: String) { self.name = name; self.directory = validDirectory(directory) }
    @discardableResult
    func moveSession(_ session: TerminalSession, to target: Workspace, at insertionIndex: Int) -> Bool {
        guard let sourceIndex = sessions.firstIndex(where: { $0 === session }),
              (0...target.sessions.count).contains(insertionIndex) else { return false }
        let index = insertionIndex - (self === target && sourceIndex < insertionIndex ? 1 : 0)
        if self === target && sourceIndex == index { return true }
        sessions.remove(at: sourceIndex)
        target.sessions.insert(session, at: index)
        return true
    }
    var saved: SavedWorkspace { .init(name: name, directory: directory, sessions: sessions.map { .init(name: $0.customName, directory: $0.activePane.directory) }) }
}
