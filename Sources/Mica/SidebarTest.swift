import AppKit

@MainActor
enum SidebarTest {
    static func run(window: TerminalWindow) -> [String: Bool] {
        var checks: [String: Bool] = [:]
        let source = Workspace(name: "Source", directory: "/private/tmp")
        let target = Workspace(name: "Target", directory: "/private/tmp")
        let tabs = ["A", "B", "C"].map { TerminalSession(directory: "/private/tmp", name: $0) }
        source.sessions = tabs
        checks["reorder_downward"] = source.moveSession(tabs[0], to: source, at: 3) && source.sessions.map(\.id) == [tabs[1].id, tabs[2].id, tabs[0].id]
        checks["reorder_upward"] = source.moveSession(tabs[0], to: source, at: 0) && source.sessions.map(\.id) == tabs.map(\.id)
        checks["reorder_invalid_and_noop"] = !source.moveSession(tabs[0], to: source, at: -1) && !source.moveSession(tabs[0], to: source, at: 99) && source.moveSession(tabs[0], to: source, at: 1) && source.sessions.map(\.id) == tabs.map(\.id)
        checks["move_between_workspaces"] = source.moveSession(tabs[0], to: target, at: 0) && target.sessions.first === tabs[0] && source.sessions.count == 2
        if let encoded = try? JSONEncoder().encode([source.saved, target.saved]),
           let saved = try? JSONDecoder().decode([SavedWorkspace].self, from: encoded) {
            checks["reordered_sessions_persist"] = saved[0].sessions.map(\.name) == ["B", "C"] && saved[1].sessions.first?.name == "A"
        }
        let restored = TerminalWindow(saved: [.init(name: "Empty", directory: "/private/tmp", sessions: []), target.saved])
        checks["empty_workspace_restoration"] = restored.workspaces[0].sessions.isEmpty && restored.selected.customName == "A"
        restored.window?.close()

        guard let table = findTable(window.window?.contentView), window.sessions.count >= 2 else {
            checks["sidebar_available"] = false; return checks
        }
        let original = window.selected!
        let pid = original.activePane.terminal.process.shellPid
        let cell = table.view(atColumn: 0, row: 1, makeIfNecessary: true)
        checks["sidebar_native_drag_preview"] = (cell as? NSTableCellView)?.draggingImageComponents.count == 2
        window.nextSession()
        checks["switch_keeps_sidebar_cells"] = table.view(atColumn: 0, row: 1, makeIfNecessary: true) === cell
        checks["sidebar_icon_selection_style"] = (1..<table.numberOfRows).allSatisfy {
            table.rowView(atRow: $0, makeIfNecessary: true)?.interiorBackgroundStyle == .normal
        }
        window.previousSession()
        let drag = SidebarDrag(source: table)
        defer { drag.draggingPasteboard.releaseGlobally(); table.setDropRow(-1, dropOperation: .above) }
        checks["workspace_header_not_draggable"] = window.tableView(table, pasteboardWriterForRow: 0) == nil
        if let item = window.tableView(table, pasteboardWriterForRow: 1) {
            drag.draggingPasteboard.writeObjects([item])
            let moved = window.sessions[0]
            checks["native_tab_drop"] = window.tableView(table, validateDrop: drag, proposedRow: table.numberOfRows, proposedDropOperation: .above) == .move && window.tableView(table, acceptDrop: drag, row: table.numberOfRows, dropOperation: .above) && window.sessions.last === moved
            checks["drag_preserves_active_shell"] = window.selected === original && original.activePane.terminal.process.shellPid == pid && window.sidebarSelectionMatchesSession
            checks["native_tab_drop_back"] = window.tableView(table, acceptDrop: drag, row: 1, dropOperation: .above) && window.sessions.first === moved
            drag.source = nil
            checks["reject_external_tab_drag"] = window.tableView(table, validateDrop: drag, proposedRow: 1, proposedDropOperation: .above).isEmpty && !window.tableView(table, acceptDrop: drag, row: 1, dropOperation: .above)
        }
        return checks
    }
    private static func findTable(_ view: NSView?) -> NSTableView? {
        if let table = view as? NSTableView { return table }
        for child in view?.subviews ?? [] { if let table = findTable(child) { return table } }
        return nil
    }
}

/// Sends the same pasteboard and source information as a local NSTableView drag.
@MainActor
private final class SidebarDrag: NSObject, NSDraggingInfo {
    var source: NSTableView?
    init(source: NSTableView) { self.source = source }
    let draggingPasteboard = NSPasteboard.withUniqueName()
    var draggingDestinationWindow: NSWindow? { source?.window }
    var draggingSourceOperationMask: NSDragOperation { .move }
    var draggingLocation: NSPoint { .zero }
    var draggedImageLocation: NSPoint { .zero }
    nonisolated var draggedImage: NSImage? { nil }
    var draggingSource: Any? { source }
    var draggingSequenceNumber: Int { 1 }
    var draggingFormation: NSDraggingFormation = .none
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    nonisolated override func namesOfPromisedFilesDropped(atDestination dropDestination: URL) -> [String]? { nil }
    func resetSpringLoading() {}
    func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions = [], for view: NSView?, classes: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:], using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
}
