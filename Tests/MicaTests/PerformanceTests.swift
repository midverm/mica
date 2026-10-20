import AppKit
import Darwin
import XCTest
@testable import Mica

final class PerformanceTests: XCTestCase {
    func testUnopenedSessionAllocation() async {
        await MainActor.run {
            _ = NSApplication.shared
            Settings.register()
            autoreleasepool {
                let initialMemory = residentBytes()
                let start = DispatchTime.now().uptimeNanoseconds
                let sessions = (0..<64).map { _ in TerminalSession(directory: "/private/tmp") }
                let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
                let memory = Double(residentBytes() - initialMemory) / 1_048_576
                print(String(format: "MICA_RESTORE_BENCH: 64 unopened sessions, %.2f ms, %.2f MiB resident increase", elapsed, memory))
                XCTAssertTrue(sessions.allSatisfy { !$0.activePane.started })
                XCTAssertTrue(sessions.allSatisfy { !$0.activePane.isTerminalLoaded })
                sessions.forEach { $0.stop() }
                XCTAssertTrue(sessions.allSatisfy { !$0.activePane.isTerminalLoaded })
            }
        }
    }

    func testLazyTerminalUsesCurrentSettingsAndLoadsOnce() async {
        await MainActor.run {
            _ = NSApplication.shared
            Settings.register()
            let pane = TerminalPane(directory: "/private/tmp")
            pane.frame = NSRect(x: 0, y: 0, width: 640, height: 420)
            pane.applySettings()
            XCTAssertFalse(pane.isTerminalLoaded)
            XCTAssertFalse(pane.hasJobs)
            let terminal = pane.terminal
            XCTAssertTrue(pane.isTerminalLoaded)
            XCTAssertTrue(terminal === pane.terminal)
            XCTAssertEqual(terminal.font, Settings.font)
            XCTAssertGreaterThan(terminal.terminalDimensions.cols, 40)
            XCTAssertFalse(terminal.process.running)
            terminal.feed(text: "KEEP_SELECTION")
            terminal.selectAll()
            let selection = terminal.getSelection()
            XCTAssertTrue(selection?.contains("KEEP_SELECTION") == true)
            pane.applySettings()
            XCTAssertEqual(terminal.getSelection(), selection)
            pane.stop()
        }
    }
}

private func residentBytes() -> Int64 {
    var info = proc_taskinfo()
    let size = MemoryLayout<proc_taskinfo>.size
    guard proc_pidinfo(getpid(), PROC_PIDTASKINFO, 0, &info, Int32(size)) == size else { return 0 }
    return Int64(info.pti_resident_size)
}
