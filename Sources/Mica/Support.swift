import AppKit
import Darwin
import SwiftTerm

let isMemoryTest = CommandLine.arguments.contains("--memory-test")
let isSmokeTest = CommandLine.arguments.contains("--smoke-test") || isMemoryTest

enum Settings {
    static let defaults: UserDefaults = isSmokeTest ? UserDefaults(suiteName: "app.mica.smoke")! : .standard
    static func register() {
        defaults.register(defaults: ["fontSize": 14.0, "fontName": "System Mono", "theme": "Dark",
                                    "scrollback": 10000, "optionMeta": true, "restore": true, "gpu": true])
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
    static var surface: NSColor { NSColor(hex: dark ? 0x16191e : 0xf5f6f8) }
    static var ink: NSColor { NSColor(hex: dark ? 0xe1e5eb : 0x252a30) }
    static var accent: NSColor { NSColor(hex: dark ? 0xa8c9bd : 0x34725f) }
    static var ansi: [SwiftTerm.Color] {
        let colors = dark
            ? [0x252a30, 0xe88a83, 0x99c18d, 0xe5c07b, 0x8cace3, 0xc49bce, 0x82c7c1, 0xdce0e5,
               0x707880, 0xf2a39a, 0xb6dca6, 0xf4d99e, 0xa9c5ee, 0xdab5e1, 0xa4ded8, 0xf5f5f0]
            : [0x252a30, 0xb13f3a, 0x397443, 0x956218, 0x345ea0, 0x8c4799, 0x277c82, 0xd3d6dc,
               0x70757e, 0xc44e45, 0x41814d, 0xa57222, 0x4570b2, 0xa75bb1, 0x328d93, 0xf6f7f8]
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
    let button = NSButton(image: NSImage(systemSymbolName: symbol, accessibilityDescription: help)!, target: target, action: action)
    button.bezelStyle = .accessoryBarAction
    button.isBordered = false
    button.contentTintColor = .secondaryLabelColor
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
}

func validDirectory(_ path: String) -> String {
    var directory: ObjCBool = false
    return FileManager.default.fileExists(atPath: path, isDirectory: &directory) && directory.boolValue
        ? path : FileManager.default.homeDirectoryForCurrentUser.path
}

func abbreviatedPath(_ path: String) -> String {
    let home = FileManager.default.homeDirectoryForCurrentUser.path
    if path == home { return "~" }
    return path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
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
