import XCTest
import SwiftTerm
@testable import Mica

final class TerminalTests: XCTestCase {
    private final class Sink: TerminalDelegate {
        func send(source: Terminal, data: ArraySlice<UInt8>) {}
    }
    func testShellQuotingAndPathBoundaries() {
        XCTAssertEqual(shellQuote("hello world"), "'hello world'")
        XCTAssertEqual(shellQuote("a'b"), "'a'\\''b'")
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        XCTAssertEqual(abbreviatedPath(home), "~")
        XCTAssertEqual(abbreviatedPath(home + "/code"), "~/code")
        XCTAssertEqual(abbreviatedPath(home + "-other"), home + "-other")
        XCTAssertEqual(validDirectory("/mica-definitely-does-not-exist"), home)
    }
    func testSessionPersistenceRoundTrip() throws {
        let saved = [SavedWorkspace(name: "Test", directory: "/tmp", sessions: [.init(name: "server", directory: "/tmp")])]
        let decoded = try JSONDecoder().decode([SavedWorkspace].self, from: JSONEncoder().encode(saved))
        XCTAssertEqual(decoded.first?.sessions.first?.name, "server")
        XCTAssertEqual(decoded.first?.directory, "/tmp")
    }
    func testChildProcessDetection() throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sleep")
        process.arguments = ["20"]
        try process.run()
        defer { if process.isRunning { process.terminate() }; process.waitUntilExit() }
        XCTAssertTrue(childProcesses(getpid()).contains(process.processIdentifier))
    }
    func testVTEmulationAndBoundedHistory() {
        let sink = Sink()
        let terminal = Terminal(delegate: sink, options: TerminalOptions(cols: 80, rows: 24, scrollback: 100))
        terminal.feed(text: "normal\r\n\u{1b}[31mred\u{1b}[0m λ 日本語\r\n")
        var snapshot = terminal.contentSnapshot(region: .viewport)
        XCTAssertTrue(snapshot.rows.map(\.text).joined(separator: "\n").contains("red λ 日本語"))
        terminal.feed(text: "\u{1b}[?1049hOTHER")
        XCTAssertTrue(terminal.inputStateSnapshot().isAlternateBuffer)
        terminal.feed(text: "\u{1b}[?1049l")
        XCTAssertFalse(terminal.inputStateSnapshot().isAlternateBuffer)
        XCTAssertTrue(terminal.contentSnapshot(region: .viewport).rows.map(\.text).joined().contains("normal"))
        terminal.feed(text: "\u{1b}[?2004h\u{1b}[?1004h")
        XCTAssertTrue(terminal.inputStateSnapshot().bracketedPasteMode)
        XCTAssertTrue(terminal.inputStateSnapshot().focusReportingEnabled)
        for i in 0..<1000 { terminal.feed(text: "line \(i)\r\n") }
        snapshot = terminal.contentSnapshot(region: .history(maximumScrollbackRows: 5000))
        XCTAssertLessThanOrEqual(snapshot.rows.count, 124)
        XCTAssertTrue(snapshot.rows.map(\.text).joined().contains("line 999"))
        terminal.resize(cols: 120, rows: 30)
        XCTAssertEqual(terminal.inputStateSnapshot().dimensions, TerminalDimensions(cols: 120, rows: 30))
    }
    func testRealPTYEnvironmentExitAndDirectory() {
        let ended = expectation(description: "Real PTY process exited")
        var status: Int32?
        let terminal = HeadlessTerminal(onEnd: { code in status = code; ended.fulfill() })
        terminal.process.startProcess(executable: "/bin/zsh", args: ["-f", "-c", "test -t 0 && test -t 1 && printf 'PTY_OK\\n'; pwd; printf '\\033[32mCOLOR_OK\\033[0m\\n'; exit 23"],
                                      environment: ["TERM=xterm-256color", "LANG=en_US.UTF-8"], currentDirectory: "/private/tmp")
        wait(for: [ended], timeout: 8)
        XCTAssertEqual(status, 23)
        let output = terminal.terminalContentSnapshot(region: .viewport).rows.map(\.text).joined(separator: "\n")
        XCTAssertTrue(output.contains("PTY_OK"))
        XCTAssertTrue(output.contains("/private/tmp"))
        XCTAssertTrue(output.contains("COLOR_OK"))
        XCTAssertFalse(terminal.process.running)
    }
    func testParserThroughput() {
        let sink = Sink()
        let terminal = Terminal(delegate: sink, options: TerminalOptions(scrollback: 10000))
        let block = String(repeating: "\u{1b}[32mOK\u{1b}[0m  0123456789 abcdefghijklmnopqrstuvwxyz\r\n", count: 1000)
        let start = Date()
        for _ in 0..<100 { terminal.feed(text: block) }
        let elapsed = Date().timeIntervalSince(start)
        print(String(format: "MICA_BENCH: 100,000 ANSI lines, %.2f MiB, %.3f seconds, %.1f MiB/s", Double(block.utf8.count * 100) / 1048576, elapsed, Double(block.utf8.count * 100) / 1048576 / elapsed))
        XCTAssertTrue(terminal.contentSnapshot(region: .viewport).rows.map(\.text).joined().contains("0123456789"))
    }
}
