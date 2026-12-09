import AppKit
import Foundation

@MainActor
final class AppUpdater {
    enum State: Equatable {
        case idle(version: String)
        case checking
        case upToDate(version: String)
        case available(version: String, url: URL)
        case downloading(version: String)
        case installing(version: String)
        case error(String)
    }

    static let shared = AppUpdater()

    private struct GitHubRelease: Decodable {
        struct Asset: Decodable {
            let name: String
            let browser_download_url: URL
        }
        let tag_name: String
        let assets: [Asset]
    }

    private(set) var state: State
    var onStateChange: ((State) -> Void)?

    private var currentTask: URLSessionDataTask?
    private var downloadTask: URLSessionDownloadTask?

    private init() {
        self.state = .idle(version: Self.currentVersion)
    }

    static var currentVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.1.0"
    }

    private func setState(_ newState: State) {
        state = newState
        onStateChange?(newState)
    }

    func checkForUpdates() {
        guard case .checking = state else {
            if case .downloading = state { return }
            if case .installing = state { return }
            currentTask?.cancel()
            setState(.checking)

            let url = URL(string: "https://api.github.com/repos/midverm/mica/releases/latest")!
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            request.setValue("Mica/\(Self.currentVersion)", forHTTPHeaderField: "User-Agent")

            currentTask = URLSession.shared.dataTask(with: request) { [weak self] data, response, error in
                DispatchQueue.main.async {
                    guard let self else { return }
                    if let error = error as NSError?, error.code == NSURLErrorCancelled { return }
                    if let error {
                        self.setState(.error("Update check failed: \(error.localizedDescription)"))
                        return
                    }
                    if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                        self.setState(.error("GitHub returned status \(http.statusCode)."))
                        return
                    }
                    guard let data, let release = try? JSONDecoder().decode(GitHubRelease.self, from: data) else {
                        self.setState(.error("Could not read release information."))
                        return
                    }
                    let latest = release.tag_name.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
                    guard Self.isVersion(latest, newerThan: Self.currentVersion) else {
                        self.setState(.upToDate(version: Self.currentVersion))
                        return
                    }
                    guard let dmg = release.assets.first(where: { $0.name.lowercased().hasSuffix(".dmg") }) else {
                        self.setState(.error("Release \(latest) has no macOS DMG asset."))
                        return
                    }
                    self.setState(.available(version: latest, url: dmg.browser_download_url))
                }
            }
            currentTask?.resume()
            return
        }
    }

    func installAvailableUpdate() {
        guard case .available(let version, let url) = state else { return }
        let targetApp = Bundle.main.bundleURL
        guard targetApp.pathExtension == "app" else {
            setState(.error("Automatic update requires running from Mica.app."))
            return
        }
        let parentDir = targetApp.deletingLastPathComponent()
        guard FileManager.default.isWritableFile(atPath: parentDir.path) else {
            setState(.error("Move Mica.app to a writable folder such as Applications to update."))
            return
        }

        setState(.downloading(version: version))
        downloadTask?.cancel()
        downloadTask = URLSession.shared.downloadTask(with: url) { [weak self] tempURL, response, error in
            if let error = error as NSError?, error.code == NSURLErrorCancelled { return }
            if let error {
                DispatchQueue.main.async { self?.setState(.error("Download failed: \(error.localizedDescription)")) }
                return
            }
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                DispatchQueue.main.async { self?.setState(.error("Download failed (HTTP \(http.statusCode)).")) }
                return
            }
            guard let tempURL else {
                DispatchQueue.main.async { self?.setState(.error("Downloaded file missing.")) }
                return
            }

            let dmgURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("mica-update-\(UUID().uuidString).dmg")
            do {
                try FileManager.default.moveItem(at: tempURL, to: dmgURL)
            } catch {
                DispatchQueue.main.async { self?.setState(.error("Could not save update: \(error.localizedDescription)")) }
                return
            }

            DispatchQueue.main.async {
                self?.setState(.installing(version: version))
            }

            DispatchQueue.global(qos: .userInitiated).async {
                let result = Self.stageApp(fromDMG: dmgURL)
                try? FileManager.default.removeItem(at: dmgURL)
                DispatchQueue.main.async {
                    guard let self else { return }
                    switch result {
                    case .failure(let err):
                        self.setState(.error(err.message))
                    case .success(let stagedApp):
                        self.finishAndRelaunch(stagedApp: stagedApp, targetApp: targetApp, version: version)
                    }
                }
            }
        }
        downloadTask?.resume()
    }

    private func finishAndRelaunch(stagedApp: URL, targetApp: URL, version: String) {
        guard let delegate = NSApp.delegate as? AppDelegate else {
            try? FileManager.default.removeItem(at: stagedApp.deletingLastPathComponent())
            setState(.error("Could not prepare relaunch."))
            return
        }
        guard delegate.prepareForUpdateRelaunch() else {
            try? FileManager.default.removeItem(at: stagedApp.deletingLastPathComponent())
            setState(.available(version: version, url: targetApp))
            checkForUpdates()
            return
        }

        let pid = String(ProcessInfo.processInfo.processIdentifier)
        let helper = Process()
        helper.executableURL = URL(fileURLWithPath: "/bin/sh")
        helper.arguments = [
            "-c",
            """
            while kill -0 "$1" 2>/dev/null; do sleep 0.1; done
            backup="$3.backup.$$"
            if mv "$3" "$backup" && mv "$2" "$3"; then
                rm -rf "$backup"
            else
                [ -d "$backup" ] && mv "$backup" "$3"
                exit 1
            fi
            rm -rf "$(dirname "$2")"
            xattr -dr com.apple.quarantine "$3" 2>/dev/null || true
            open -n "$3"
            """,
            "mica-updater",
            pid,
            stagedApp.path,
            targetApp.path
        ]
        do {
            try helper.run()
            NSApp.terminate(nil)
        } catch {
            try? FileManager.default.removeItem(at: stagedApp.deletingLastPathComponent())
            setState(.error("Could not launch updater: \(error.localizedDescription)"))
        }
    }

    private nonisolated static func stageApp(fromDMG dmgURL: URL) -> Result<URL, UpdateMessageError> {
        let fm = FileManager.default
        let workDir = fm.temporaryDirectory.appendingPathComponent("mica-stage-\(UUID().uuidString)", isDirectory: true)
        let mountDir = workDir.appendingPathComponent("mnt", isDirectory: true)
        let stagedApp = workDir.appendingPathComponent("Mica.app", isDirectory: true)
        do {
            try fm.createDirectory(at: mountDir, withIntermediateDirectories: true)
        } catch {
            return .failure(UpdateMessageError("Could not create temporary mount folder."))
        }

        let attach = Process()
        attach.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        attach.arguments = ["attach", dmgURL.path, "-nobrowse", "-readonly", "-mountpoint", mountDir.path]
        attach.standardOutput = Pipe()
        attach.standardError = Pipe()
        do {
            try attach.run()
            attach.waitUntilExit()
        } catch {
            try? fm.removeItem(at: workDir)
            return .failure(UpdateMessageError("Could not mount downloaded DMG."))
        }
        guard attach.terminationStatus == 0 else {
            try? fm.removeItem(at: workDir)
            return .failure(UpdateMessageError("Downloaded DMG could not be mounted."))
        }

        defer {
            let detach = Process()
            detach.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
            detach.arguments = ["detach", mountDir.path, "-force"]
            detach.standardOutput = Pipe()
            detach.standardError = Pipe()
            try? detach.run()
            detach.waitUntilExit()
            try? fm.removeItem(at: mountDir)
        }

        let mountedApp = mountDir.appendingPathComponent("Mica.app", isDirectory: true)
        guard fm.fileExists(atPath: mountedApp.path) else {
            try? fm.removeItem(at: workDir)
            return .failure(UpdateMessageError("Mica.app was not found inside the DMG."))
        }

        let copy = Process()
        copy.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        copy.arguments = [mountedApp.path, stagedApp.path]
        copy.standardOutput = Pipe()
        copy.standardError = Pipe()
        do {
            try copy.run()
            copy.waitUntilExit()
        } catch {
            try? fm.removeItem(at: workDir)
            return .failure(UpdateMessageError("Could not copy updated app."))
        }
        guard copy.terminationStatus == 0 else {
            try? fm.removeItem(at: workDir)
            return .failure(UpdateMessageError("Failed to stage updated app."))
        }
        return .success(stagedApp)
    }

    private struct UpdateMessageError: Error {
        let message: String
        init(_ message: String) { self.message = message }
    }

    static func isVersion(_ candidate: String, newerThan current: String) -> Bool {
        let a = candidate.split(separator: ".").map { Int($0) ?? 0 }
        let b = current.split(separator: ".").map { Int($0) ?? 0 }
        let count = max(a.count, b.count)
        for i in 0..<count {
            let lhs = i < a.count ? a[i] : 0
            let rhs = i < b.count ? b[i] : 0
            if lhs != rhs { return lhs > rhs }
        }
        return false
    }
}
