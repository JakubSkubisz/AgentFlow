import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
import ServiceManagement

/// What the helper (bridge) writes to ~/.agentflow/status.json (bridge/agentflow_bridge/status.py).
struct BridgeStatus: Decodable {
    struct TaskInfo: Decodable {
        var agent: String?
        var project: String?
        var step: String?
        var approval: String?
        var started_at: Double?
    }
    struct LastTask: Decodable {
        var agent: String?
        var project: String?
        var ok: Bool?
        var summary: String?
        var at: Double?
    }
    struct Claude: Decodable {
        var found: Bool?
        var loggedIn: Bool?
        var plan: String?
    }
    var pid: Int?
    var server: String?
    var task: TaskInfo?
    var last_task: LastTask?
    var claude: Claude?
    var dictation: Bool?
}

struct Folder: Identifiable, Hashable {
    var name: String
    var path: String
    var id: String { name }
}

/// Sets up and runs the helper. All work that touches files or processes goes through the
/// bundled bridge (`python -m agentflow_bridge.setup …`), so the rules stay in one place.
@MainActor
final class Helper: ObservableObject {
    static let shared = Helper()

    enum Phase: Equatable {
        case starting
        case settingUp
        case needClaude
        case needSignIn
        case needFolders
        case pairing(code: String?)
        case pairingExpired
        case running
        case paused
        case problem(String)
    }

    @Published var phase: Phase = .starting
    @Published var status: BridgeStatus?
    @Published var folders: [Folder] = []
    @Published var loginItemOn = false
    @Published var typingAllowed = CGPreflightPostEventAccess()
    @Published var message: String?

    var isReady: Bool { phase == .running || phase == .paused }

    // MARK: paths
    private let fm = FileManager.default
    private var home: URL { fm.homeDirectoryForCurrentUser }
    private var support: URL { home.appending(path: "Library/Application Support/AgentFlow/Helper") }
    private var bridgeDir: URL { support.appending(path: "bridge") }
    private var python: URL { bridgeDir.appending(path: ".venv/bin/python") }
    private var configFile: URL { home.appending(path: ".agentflow/bridge.toml") }
    private var tokenFile: URL { home.appending(path: ".agentflow/bridge-token") }
    private var statusFile: URL { home.appending(path: ".agentflow/status.json") }
    private var logDir: URL { home.appending(path: "Library/Logs/AgentFlow") }
    var logFile: URL { logDir.appending(path: "helper.log") }
    private var resources: URL { Bundle.main.resourceURL! }
    private var server: String {
        ((try? String(contentsOf: resources.appending(path: "server.txt"), encoding: .utf8)) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
    private let oldAgent = "com.agentflow.helper"

    private var claude: URL?
    private var bridge: Process?
    private var pairProcess: Process?
    private var stopping = false
    private var restartDelay: Double = 5
    private var failingSince: Date?
    private var retryTask: Task<Void, Never>?
    private var poll: Timer?
    private var pasteWatch: Timer?

    var paused: Bool {
        get { UserDefaults.standard.bool(forKey: "paused") }
        set { UserDefaults.standard.set(newValue, forKey: "paused") }
    }

    // MARK: the menu-bar icon
    var iconName: String {
        switch phase {
        case .running:
            if status?.task?.approval != nil { return "exclamationmark.bubble.fill" }
            if status?.task != nil { return "bolt.circle.fill" }
            if status?.server == "unreachable" { return "wifi.exclamationmark" }
            return "applewatch.radiowaves.left.and.right"
        case .paused: return "pause.circle"
        case .starting, .settingUp: return "hourglass"
        default: return "exclamationmark.triangle"
        }
    }

    // MARK: start-up and setup steps

    /// Runs every check in order and stops at the first one that needs the user.
    func boot() async {
        message = nil
        loginItemOn = SMAppService.mainApp.status == .enabled
        typingAllowed = CGPreflightPostEventAccess()
        takeOverFromInstaller()
        if bridge?.isRunning == true { phase = paused ? .paused : .running; return }
        guard await ensureEnvironment() else { return }
        claude = findClaude()
        guard let claude else { phase = .needClaude; return }
        guard await signedIn(claude) else { phase = .needSignIn; return }
        if fm.fileExists(atPath: configFile.path) {
            _ = await setup(["config", "--server", server, "--claude", claude.path])
        }
        await loadFolders()
        guard !folders.isEmpty else { phase = .needFolders; return }
        if let other = otherHelperRunning() {
            phase = .problem("Another AgentFlow helper is running (process \(other), started from Terminal). Close it, then click Try again.")
            return
        }
        let (rc, _) = await setup(["check"])
        if rc == 3 {
            phase = .problem("Can't reach the AgentFlow server. Trying again by itself; check the internet connection.")
            retryLater()
            return
        }
        if rc != 0 { startPairing(); return }
        failingSince = nil
        restartDelay = 5
        if !loginItemOn && !UserDefaults.standard.bool(forKey: "askedLogin") {
            UserDefaults.standard.set(true, forKey: "askedLogin")
            setLoginItem(true)
        }
        if paused { phase = .paused } else { startBridge() }
        SetupWindow.close()
    }

    /// The earlier installer (ADR 0016) ran the helper as a LaunchAgent; this app runs it now.
    private func takeOverFromInstaller() {
        let plist = home.appending(path: "Library/LaunchAgents/\(oldAgent).plist")
        guard fm.fileExists(atPath: plist.path) else { return }
        _ = runSync(URL(filePath: "/bin/launchctl"), ["bootout", "gui/\(getuid())/\(oldAgent)"])
        try? fm.removeItem(at: plist)
    }

    /// Copies the bundled helper into Application Support and lets uv set up its own Python.
    private func ensureEnvironment() async -> Bool {
        let bundled = (try? String(contentsOf: resources.appending(path: "bridge/VERSION"), encoding: .utf8)) ?? "?"
        let installed = (try? String(contentsOf: bridgeDir.appending(path: "VERSION"), encoding: .utf8)) ?? ""
        if bundled == installed && fm.isExecutableFile(atPath: python.path) { return true }
        phase = .settingUp
        do {
            try fm.createDirectory(at: support.appending(path: "bin"), withIntermediateDirectories: true)
            try fm.createDirectory(at: logDir, withIntermediateDirectories: true)
            try? fm.removeItem(at: bridgeDir.appending(path: "agentflow_bridge"))
            for name in ["agentflow_bridge", "pyproject.toml", "uv.lock"] {
                let dst = bridgeDir.appending(path: name)
                try? fm.removeItem(at: dst)
                try fm.createDirectory(at: bridgeDir, withIntermediateDirectories: true)
                try fm.copyItem(at: resources.appending(path: "bridge/\(name)"), to: dst)
            }
            let uv = support.appending(path: "bin/uv")
            try? fm.removeItem(at: uv)
            try fm.copyItem(at: resources.appending(path: "uv"), to: uv)
            var env = ProcessInfo.processInfo.environment
            env["UV_PYTHON_INSTALL_DIR"] = support.appending(path: "python").path
            env["UV_CACHE_DIR"] = support.appending(path: "cache").path
            let (rc, _) = await run(uv, ["sync", "--project", bridgeDir.path, "--frozen", "--no-dev",
                                         "--managed-python", "--python", "3.12"],
                                    env: env, logTo: logDir.appending(path: "install.log"))
            try? fm.removeItem(at: support.appending(path: "cache"))
            guard rc == 0 else {
                phase = .problem("Setup couldn't download what it needs. Check the internet connection, then click Try again.")
                return false
            }
            try? fm.removeItem(at: bridgeDir.appending(path: "VERSION"))
            try fm.copyItem(at: resources.appending(path: "bridge/VERSION"), to: bridgeDir.appending(path: "VERSION"))
            return true
        } catch {
            phase = .problem("Setup failed: \(error.localizedDescription)")
            return false
        }
    }

    private func findClaude() -> URL? {
        let candidates = ["\(home.path)/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]
        for c in candidates where fm.isExecutableFile(atPath: c) { return URL(filePath: c) }
        let (rc, out) = runSync(URL(filePath: "/bin/zsh"), ["-lc", "command -v claude"])
        let path = out.trimmingCharacters(in: .whitespacesAndNewlines)
        return rc == 0 && fm.isExecutableFile(atPath: path) ? URL(filePath: path) : nil
    }

    private func signedIn(_ claude: URL) async -> Bool {
        let (_, out) = await run(claude, ["auth", "status", "--json"])
        guard let data = out.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
        return obj["loggedIn"] as? Bool == true
    }

    /// Opens Terminal running the user's own `claude`, which shows Anthropic's sign-in.
    /// AgentFlow never sees it.
    func openSignIn() {
        guard let claude else { return }
        let script = fm.temporaryDirectory.appending(path: "AgentFlow - Sign in to Claude Code.command")
        let q = "'" + claude.path.replacingOccurrences(of: "'", with: "'\\''") + "'"
        try? "#!/bin/zsh\nclear\necho 'Sign in to Claude Code with your Claude account. Close this window when you are done.'\n\(q)\n"
            .write(to: script, atomically: true, encoding: .utf8)
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        NSWorkspace.shared.open(script)
    }

    func openInstallPage() {
        NSWorkspace.shared.open(URL(string: "https://code.claude.com/docs/en/setup")!)
    }

    // MARK: folders

    func loadFolders() async {
        guard fm.fileExists(atPath: configFile.path) else { folders = []; return }
        let (rc, out) = await setup(["folders"])
        guard rc == 0 else { folders = []; return }
        folders = out.split(separator: "\n").compactMap { line in
            guard let r = line.range(of: ": ") else { return nil }
            return Folder(name: String(line[..<r.lowerBound]), path: String(line[r.upperBound...]))
        }
    }

    func addFolders() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Allow"
        panel.message = "Pick the project folders Claude Code may work in. It can't touch anything else."
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        Task { await saveFolders(folders.map(\.path) + panel.urls.map(\.path)) }
    }

    func removeFolder(_ f: Folder) {
        guard folders.count > 1 else { message = "Keep at least one folder. Add another first."; return }
        Task { await saveFolders(folders.filter { $0 != f }.map(\.path)) }
    }

    private func saveFolders(_ paths: [String]) async {
        guard let claude = claude ?? findClaude() else { phase = .needClaude; return }
        // The list given replaces the folders; folders already named keep their names.
        let (rc, out) = await setup(["config", "--server", server, "--claude", claude.path] + paths)
        if rc != 0 { message = out.trimmingCharacters(in: .whitespacesAndNewlines); return }
        message = nil
        await loadFolders()
        if phase == .running { restartBridge() } else if phase == .needFolders { await boot() }
    }

    // MARK: pairing

    func startPairing() {
        pairProcess?.terminate()
        phase = .pairing(code: nil)
        SetupWindow.show()
        let codeFile = fm.temporaryDirectory.appending(path: "agentflow-code-\(UUID().uuidString)")
        fm.createFile(atPath: codeFile.path, contents: nil)
        let p = makeSetupProcess(["pair", codeFile.path])
        p.terminationHandler = { proc in
            Task { @MainActor in
                try? FileManager.default.removeItem(at: codeFile)
                self.pairProcess = nil
                if proc.terminationStatus == 0 { await self.boot() } else if case .pairing = self.phase { self.phase = .pairingExpired }
            }
        }
        do { try p.run() } catch { phase = .problem("Couldn't start pairing."); return }
        pairProcess = p
        Task {
            for _ in 0..<60 {
                try? await Task.sleep(for: .milliseconds(500))
                if let code = try? String(contentsOf: codeFile, encoding: .utf8), code.count == 6 {
                    if case .pairing = phase { phase = .pairing(code: code) }
                    return
                }
                if !p.isRunning { return }
            }
        }
    }

    // MARK: running the helper

    func startBridge() {
        guard bridge?.isRunning != true else { return }
        try? fm.createDirectory(at: logDir, withIntermediateDirectories: true)
        if !fm.fileExists(atPath: logFile.path) { fm.createFile(atPath: logFile.path, contents: nil) }
        guard let out = try? FileHandle(forWritingTo: logFile) else { phase = .problem("Can't write the log."); return }
        out.seekToEndOfFile()
        let p = Process()
        p.executableURL = python
        p.arguments = ["-m", "agentflow_bridge"]
        p.currentDirectoryURL = bridgeDir
        var env = ProcessInfo.processInfo.environment
        let claudeDir = (claude ?? findClaude())?.deletingLastPathComponent().path ?? ""
        env["PATH"] = "\(claudeDir):/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin"
        env["AGENTFLOW_PARENT_PID"] = String(getpid())
        p.environment = env
        p.standardOutput = out
        p.standardError = out
        p.terminationHandler = { proc in
            Task { @MainActor in self.bridgeEnded(proc.terminationStatus) }
        }
        stopping = false
        do { try p.run() } catch { phase = .problem("Couldn't start the helper: \(error.localizedDescription)"); return }
        bridge = p
        phase = .running
        startPolling()
    }

    private func bridgeEnded(_ code: Int32) {
        bridge = nil
        status = nil
        if stopping || paused { return }
        if code == 2 {                          // the server refused the token: removed on the phone or expired
            message = "This Mac was removed from your AgentFlow account. Pair it again."
            startPairing()
            return
        }
        phase = .problem("The helper stopped. Restarting…")
        retryLater()
    }

    /// The helper stopped, or the server couldn't be reached (it was down, or the Mac just woke):
    /// start again by ourselves, after 5 s doubling to 60 s, for up to a day (then "Try again").
    /// Before 2026-12-13 a failed check waited for "Try again", so the Mac stayed offline.
    private func retryLater() {
        let since = failingSince ?? Date()
        failingSince = since
        guard Date().timeIntervalSince(since) < 24 * 3600 else { return }
        let delay = restartDelay
        restartDelay = min(restartDelay * 2, 60)
        retryTask?.cancel()                     // one pending retry at a time, even after "Try again"
        retryTask = Task {
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, self.bridge == nil, !self.paused, case .problem = self.phase else { return }
            await self.boot()
        }
    }

    func stopBridge() {
        stopping = true
        pasteWatch?.invalidate()
        bridge?.terminate()
        bridge = nil
        pairProcess?.terminate()
        poll?.invalidate()
    }

    func restartBridge() {
        stopBridge()
        Task {
            try? await Task.sleep(for: .seconds(1))
            restartDelay = 5
            startBridge()
        }
    }

    func setPaused(_ on: Bool) {
        paused = on
        if on {
            stopBridge()
            phase = .paused
        } else {
            Task { await boot() }
        }
    }

    private func startPolling() {
        pasteWatch?.invalidate()
        pasteWatch = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { _ in
            Task { @MainActor in self.pasteIfAsked() }
        }
        poll?.invalidate()
        poll = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { _ in
            Task { @MainActor in self.readStatus() }
        }
        readStatus()
    }

    private func readStatus() {
        typingAllowed = CGPreflightPostEventAccess()
        guard let data = try? Data(contentsOf: statusFile),
              let s = try? JSONDecoder().decode(BridgeStatus.self, from: data),
              let pid = s.pid, pid == Int(bridge?.processIdentifier ?? -1) else { return }
        status = s
    }

    /// Type on Mac (ADR 0017): the helper has put the words on the clipboard and asks the app to
    /// press ⌘V, because macOS gives the Accessibility permission to this app, not to the helper.
    private func pasteIfAsked() {
        let req = home.appending(path: ".agentflow/paste-request")
        guard let attrs = try? fm.attributesOfItem(atPath: req.path),
              let nonce = try? String(contentsOf: req, encoding: .utf8) else { return }
        try? fm.removeItem(at: req)
        let fresh = ((attrs[.modificationDate] as? Date) ?? .distantPast).timeIntervalSinceNow > -5
        guard fresh, nonce.count == 16, nonce.allSatisfy(\.isHexDigit) else { return }
        var answer = "denied"
        if CGPreflightPostEventAccess() {
            let src = CGEventSource(stateID: .combinedSessionState)
            let vKey: CGKeyCode = 0x09          // kVK_ANSI_V
            let down = CGEvent(keyboardEventSource: src, virtualKey: vKey, keyDown: true)
            let up = CGEvent(keyboardEventSource: src, virtualKey: vKey, keyDown: false)
            down?.flags = .maskCommand
            up?.flags = .maskCommand
            down?.post(tap: .cghidEventTap)
            up?.post(tap: .cghidEventTap)
            answer = (down != nil && up != nil) ? "typed" : "denied"
        } else {
            typingAllowed = false
        }
        let res = home.appending(path: ".agentflow/paste-result")
        try? "\(nonce) \(answer)".write(to: res, atomically: true, encoding: .utf8)
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: res.path)
    }

    /// A helper started some other way (Terminal) would take the same tasks.
    private func otherHelperRunning() -> String? {
        let (_, out) = runSync(URL(filePath: "/usr/bin/pgrep"), ["-f", "python.* -m agentflow_bridge$"])
        let mine = bridge.map { String($0.processIdentifier) }
        return out.split(separator: "\n").map(String.init).first { $0 != mine }
    }

    // MARK: settings

    func setDictation(_ on: Bool) {
        Task {
            _ = await setup(["dictation", on ? "on" : "off"])
            restartBridge()
        }
    }

    func askForTyping() {
        _ = CGRequestPostEventAccess()      // adds AgentFlow to Accessibility and asks once
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    func setLoginItem(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            message = "Couldn't change Start at login: \(error.localizedDescription)"
        }
        loginItemOn = SMAppService.mainApp.status == .enabled
    }

    func openLog() { NSWorkspace.shared.open(logFile) }

    /// Removes the helper, its files and the login item; optionally the pairing too. The app
    /// itself goes to the Trash.
    func uninstall() {
        let alert = NSAlert()
        alert.messageText = "Remove AgentFlow from this Mac?"
        alert.informativeText = "The helper stops and its files are removed. Choose whether this Mac should also forget its pairing; if so, remove it on your iPhone too (Setup → Devices)."
        alert.addButton(withTitle: "Remove")
        alert.addButton(withTitle: "Remove and forget pairing")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        let r = alert.runModal()
        guard r != .alertThirdButtonReturn else { return }
        stopBridge()
        try? SMAppService.mainApp.unregister()
        try? fm.removeItem(at: support)
        try? fm.removeItem(at: statusFile)
        if r == .alertSecondButtonReturn {
            for f in [tokenFile, configFile, configFile.appendingPathExtension("bak")] { try? fm.removeItem(at: f) }
        }
        NSWorkspace.shared.recycle([Bundle.main.bundleURL]) { _, _ in
            Task { @MainActor in NSApp.terminate(nil) }
        }
    }

    // MARK: processes

    private func makeSetupProcess(_ args: [String]) -> Process {
        let p = Process()
        p.executableURL = python
        p.arguments = ["-m", "agentflow_bridge.setup"] + args
        p.currentDirectoryURL = bridgeDir
        return p
    }

    private func setup(_ args: [String]) async -> (Int32, String) {
        await run(python, ["-m", "agentflow_bridge.setup"] + args, cwd: bridgeDir)
    }

    private func run(_ exe: URL, _ args: [String], cwd: URL? = nil, env: [String: String]? = nil,
                     logTo: URL? = nil) async -> (Int32, String) {
        await withCheckedContinuation { cont in
            let p = Process()
            p.executableURL = exe
            p.arguments = args
            if let cwd { p.currentDirectoryURL = cwd }
            if let env { p.environment = env }
            let pipe = Pipe()
            if let logTo {
                if !FileManager.default.fileExists(atPath: logTo.path) { FileManager.default.createFile(atPath: logTo.path, contents: nil) }
                let h = try? FileHandle(forWritingTo: logTo)
                h?.seekToEndOfFile()
                p.standardOutput = h
                p.standardError = h
            } else {
                p.standardOutput = pipe
                p.standardError = pipe
            }
            let buffer = OutputBuffer()
            if logTo == nil {
                pipe.fileHandleForReading.readabilityHandler = { h in buffer.append(h.availableData) }
            }
            let piped = logTo == nil
            p.terminationHandler = { proc in
                if piped {          // output went to a file otherwise: nothing to read here
                    pipe.fileHandleForReading.readabilityHandler = nil
                    buffer.append(pipe.fileHandleForReading.readDataToEndOfFile())
                }
                cont.resume(returning: (proc.terminationStatus, buffer.text))
            }
            do { try p.run() } catch { cont.resume(returning: (-1, error.localizedDescription)) }
        }
    }

    private func runSync(_ exe: URL, _ args: [String]) -> (Int32, String) {
        let p = Process()
        p.executableURL = exe
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = Pipe()
        do { try p.run() } catch { return (-1, "") }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(data: data, encoding: .utf8) ?? "")
    }
}

final class OutputBuffer: @unchecked Sendable {
    private var data = Data()
    private let lock = NSLock()
    func append(_ d: Data) { lock.lock(); data.append(d); lock.unlock() }
    var text: String { lock.lock(); defer { lock.unlock() }; return String(data: data, encoding: .utf8) ?? "" }
}
