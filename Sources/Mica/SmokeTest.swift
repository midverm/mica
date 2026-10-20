import AppKit
import SwiftTerm

/// Deterministic integration check. Uses isolated defaults and actual PTYs;
/// never reads the user's shell configuration or writes to their home folder.
@MainActor
enum SmokeTest {
    static func run(app: AppDelegate) {
        Task { @MainActor in
            guard let window = app.windows.first else { return }
            var checks: [String: Bool] = [:]
            let pane = window.activePane
            func wait(_ milliseconds: UInt64 = 500) async { try? await Task.sleep(nanoseconds: milliseconds * 1_000_000) }
            @MainActor func waitForPolling(_ expected: Bool) async {
                for _ in 0..<40 {
                    if window.isDirectoryPolling == expected { return }
                    await wait(50)
                }
            }
            @MainActor func text(_ pane: TerminalPane) -> String { String(data: pane.terminal.getBufferAsData(), encoding: .utf8) ?? "" }
            await wait(700)
            checks["visible_window_directory_polling"] = window.isDirectoryPolling
            window.window?.orderOut(nil)
            await waitForPolling(false)
            checks["hidden_window_stops_directory_polling"] = !window.isDirectoryPolling
            window.window?.makeKeyAndOrderFront(nil)
            await waitForPolling(true)
            checks["visible_window_resumes_directory_polling"] = window.isDirectoryPolling
            pane.terminal.send(txt: "unsetopt PROMPT_SP; PS1='mica % '; printf '\\033[2J\\033[H'; printf 'Mica integration check\\n'; test -t 0 && test -t 1 && echo PTY_OK; stty size; printf '\\033[32mANSI_OK\\033[0m  Unicode: λ 日本語 ✓\\n'; cd /private/tmp; echo CWD_OK;\r")
            await wait()
            checks["real_pty"] = text(pane).contains("PTY_OK")
            checks["ansi_and_unicode"] = text(pane).contains("ANSI_OK  Unicode: λ 日本語 ✓")
            pane.refreshDirectory()
            checks["working_directory"] = pane.directory == "/private/tmp"
            checks["gpu_renderer"] = pane.terminal.isUsingMetalRenderer
            @MainActor func hasFlash(_ layer: CALayer?) -> Bool {
                guard let layer else { return false }
                if layer.animation(forKey: "visualBell") != nil { return true }
                for child in layer.sublayers ?? [] { if hasFlash(child) { return true } }
                return false
            }
            @MainActor func noFlashAfter(_ input: String) async -> Bool {
                pane.terminal.send(txt: input)
                var flashed = false
                for _ in 0..<12 {
                    await wait(25)
                    if hasFlash(pane.terminal.layer) { flashed = true }
                }
                return !flashed
            }
            pane.terminal.send(txt: "setopt BEEP\r"); await wait()
            checks["tab_completion_no_flash"] = await noFlashAfter("cd /__mica_no_such_directory_938f5\t")
            let noBellFlash = await noFlashAfter("\u{15}printf '\\007BELL_OK\\n'\r")
            checks["bell_no_flash"] = noBellFlash && pane.terminal.bellStyle == .none && text(pane).contains("BELL_OK")
            let before = pane.terminal.terminalDimensions
            window.window?.setContentSize(NSSize(width: 1030, height: 670))
            await wait()
            let after = pane.terminal.terminalDimensions
            pane.terminal.send(txt: "stty size\r")
            await wait()
            checks["resize_and_sigwinch"] = before != after && text(pane).contains("\(after.rows) \(after.cols)")
            pane.terminal.send(txt: "sleep 30\r")
            await wait()
            checks["running_job_detection"] = pane.hasJobs
            pane.terminal.send(txt: "\u{03}")
            await wait()
            pane.terminal.send(txt: "echo INTERRUPT_OK\r")
            await wait()
            checks["ctrl_c"] = text(pane).contains("INTERRUPT_OK") && !pane.hasJobs
            pane.terminal.send(txt: "sleep 30\r")
            await wait(200)
            pane.terminal.send(txt: "\u{1a}")
            await wait()
            checks["ctrl_z_suspended_job"] = pane.hasJobs
            pane.terminal.send(txt: "kill %1; wait; echo JOB_CONTROL_OK\r")
            await wait()
            checks["job_control"] = text(pane).contains("JOB_CONTROL_OK")
            window.splitRight(); await wait()
            let second = window.activePane
            checks["split_pty"] = window.selected.panes.count == 2 && second.terminal.process.shellPid != pane.terminal.process.shellPid
            checks["split_inherits_directory"] = second.directory == "/private/tmp"
            window.splitDown(); await wait(200)
            checks["nested_splits"] = window.selected.panes.count == 3 && window.activePane.terminal.terminalDimensions.rows > 8
            window.closePane(); await wait(200)
            checks["nested_split_close"] = window.selected.panes.count == 2 && second.terminal.process.running
            window.togglePaneZoom(); await wait(200)
            checks["pane_focus_mode"] = window.selected.zoomed
            checks["pane_focus_layout"] = second.terminal.terminalDimensions.cols > 60
            window.togglePaneZoom(); await wait(200)
            checks["pane_restore"] = !window.selected.zoomed && window.selected.root is NSSplitView
            second.terminal.send(txt: "printf '\\033[?1049hALT_SCREEN'; sleep 0.2; printf '\\033[?1049l'; echo ALTERNATE_OK\r")
            await wait()
            checks["alternate_screen_restore"] = text(second).contains("ALTERNATE_OK") && second.terminal.terminalInputStateSnapshot()?.isAlternateBuffer == false
            second.terminal.send(txt: "printf 'searchable-output-unique\\n'\r"); await wait()
            checks["search"] = second.terminal.findNext("searchable-output-unique")
            second.terminal.selectAll()
            checks["selection"] = second.terminal.getSelection()?.contains("searchable-output-unique") == true
            second.terminal.selectNone()
            window.newSession(); await wait()
            checks["new_session"] = window.sessions.count == 2
            checks["sidebar_selection_consistency"] = window.sidebarSelectionMatchesSession
            window.previousSession(); await wait(200)
            checks["session_switch_preserves_process"] = window.activePane === second && pane.terminal.process.running
            window.closePane(); await wait(200)
            checks["terminal_layout_after_split_close"] = pane.terminal.terminalDimensions.cols > 40 && pane.terminal.terminalDimensions.rows > 10
            checks["close_split_preserves_sibling"] = window.selected.panes.count == 1 && pane.terminal.process.running
            checks["closed_split_reaped"] = !second.terminal.process.running
            pane.terminal.send(txt: "printf 'eof-check\\n'; exit 7\r"); await wait()
            checks["exit_status"] = pane.exited && pane.exitCode == 7
            pane.restart(); await wait()
            checks["restart_shell"] = !pane.exited && pane.terminal.process.running
            pane.terminal.send(txt: "\u{04}"); await wait()
            checks["ctrl_d_eof"] = pane.exited
            pane.restart(); await wait()
            window.focusTerminal()
            checks["terminal_is_first_responder"] = window.window?.firstResponder === pane.terminal
            checks["terminal_attached_to_window"] = pane.terminal.window === window.window
            pane.terminal.pasteText("printf 'PASTE_OK\\n'")
            await wait(150)
            pane.terminal.send(txt: "\r"); await wait()
            checks["bracketed_paste"] = pane.terminal.terminalContentSnapshot(region: .viewport)?.rows.contains(where: { $0.text == "PASTE_OK" }) == true
            let pasteOutput = text(pane)
            checks.merge(SidebarTest.run(window: window)) { _, new in new }
            await wait(50)
            checks["drag_returns_terminal_focus"] = window.window?.firstResponder === window.activePane.terminal
            pane.terminal.send(txt: "PS1='mica % '; printf '\\033[2J\\033[H'; printf '\\033[1mMica\\033[0m  ·  Native macOS terminal\\n\\n'; printf '\\033[32m✓\\033[0m Real shell and pseudo-terminal\\n'; printf '\\033[32m✓\\033[0m ANSI colors, Unicode, and alternate screen\\n'; printf '\\033[32m✓\\033[0m Resize, signals, and shell job control\\n'; printf '\\033[32m✓\\033[0m Sessions, splits, search, and selection\\n\\n';\r")
            await wait()
            let path = ProcessInfo.processInfo.environment["MICA_SMOKE_OUTPUT"] ?? "/tmp/mica-smoke.json"
            let report: [String: Any] = ["checks": checks, "passed": checks.values.allSatisfy { $0 }, "dimensions": ["cols": after.cols, "rows": after.rows], "final_pane_frame": NSStringFromRect(pane.frame), "terminal_frame": NSStringFromRect(pane.terminal.frame), "paste_output": pasteOutput]
            do { try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: URL(fileURLWithPath: path)) }
            catch { NSLog("Smoke report write failed: %@", error.localizedDescription) }
            NSLog("Mica integration checks: %d passed / %d", checks.values.filter { $0 }.count, checks.count)
            if ProcessInfo.processInfo.environment["MICA_SMOKE_QUIT"] == "1" { NSApp.terminate(nil) }
        }
    }
}
