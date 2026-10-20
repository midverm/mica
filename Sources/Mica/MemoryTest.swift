import AppKit
import Darwin

/// Measures already-opened tabs with real PTYs and Metal, using isolated settings.
@MainActor
enum MemoryTest {
    static func run(app: AppDelegate) {
        Task { @MainActor in
            guard let window = app.windows.first else { return }
            window.window?.setContentSize(NSSize(width: 960, height: 640))
            var samples: [[String: Any]] = []
            var checks: [String: Bool] = [:]
            func wait(_ milliseconds: UInt64 = 500) async {
                try? await Task.sleep(nanoseconds: milliseconds * 1_000_000)
            }
            @MainActor func sample(_ label: String) {
                let memory = memoryUsage()
                let panes = window.sessions.flatMap(\.panes)
                samples.append(["phase": label, "footprint_mib": memory.footprint,
                                "resident_mib": memory.resident,
                                "sessions": window.sessions.count,
                                "metal_renderers": panes.filter { $0.terminal.isUsingMetalRenderer }.count])
                NSLog("Mica memory %@: footprint %.2f MiB, resident %.2f MiB", label, memory.footprint, memory.resident)
            }
            await wait(1000)
            window.activePane.terminal.drawMetalFrameNow()
            await wait()
            sample("one_open_tab")
            let first = window.activePane
            window.newSession(); await wait()
            window.activePane.terminal.drawMetalFrameNow(); await wait()
            sample("two_open_tabs")
            window.newSession(); await wait()
            window.activePane.terminal.drawMetalFrameNow(); await wait()
            sample("three_open_tabs")
            first.terminal.send(txt: "printf '\\nMICA_BACKGROUND_OK\\n'\r")
            await wait()
            checks["background_shell_keeps_running"] = first.terminal.process.running
            checks["background_output_kept"] = first.terminal.terminalContentSnapshot(region: .viewport)?.rows.contains { $0.text == "MICA_BACKGROUND_OK" } == true
            var switchTimes: [Double] = []
            for _ in 0..<18 {
                let start = DispatchTime.now().uptimeNanoseconds
                window.previousSession()
                switchTimes.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
                await wait(100)
                window.activePane.terminal.drawMetalFrameNow()
            }
            await wait(1000)
            sample("after_18_tab_switches")
            checks["selected_tab_uses_gpu"] = window.activePane.terminal.isUsingMetalRenderer
            checks["hidden_tabs_release_gpu"] = window.sessions.flatMap(\.panes).filter { $0.terminal.isUsingMetalRenderer }.count == 1
            checks["all_shells_alive"] = window.sessions.allSatisfy { $0.activePane.terminal.process.running }
            window.splitRight(); await wait()
            checks["split_panes_use_gpu"] = window.selected.panes.allSatisfy { $0.terminal.isUsingMetalRenderer }
            sample("two_visible_split_panes")
            window.togglePaneZoom(); await wait()
            checks["focused_pane_only_uses_gpu"] = window.selected.panes.filter { $0.terminal.isUsingMetalRenderer }.count == 1
            window.togglePaneZoom(); await wait()
            checks["restored_split_panes_use_gpu"] = window.selected.panes.allSatisfy { $0.terminal.isUsingMetalRenderer }
            window.closePane(); await wait()
            sample("split_closed")
            let report: [String: Any] = ["samples": samples, "checks": checks,
                "passed": checks.values.allSatisfy { $0 }, "tab_switch_ms": switchTimes,
                "font": Settings.font.fontName, "font_size": Settings.font.pointSize,
                "scrollback": Settings.defaults.integer(forKey: "scrollback")]
            let path = ProcessInfo.processInfo.environment["MICA_MEMORY_OUTPUT"] ?? "/tmp/mica-memory.json"
            do {
                try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
                    .write(to: URL(fileURLWithPath: path))
            } catch { NSLog("Mica memory report failed: %@", error.localizedDescription) }
            NSApp.terminate(nil)
        }
    }

    private static func memoryUsage() -> (footprint: Double, resident: Double) {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return (0, 0) }
        return (Double(info.phys_footprint) / 1_048_576, Double(info.resident_size) / 1_048_576)
    }
}
