import Foundation
import SwiftData
import SwiftUI

/// Ties the watch link, recorder and backend together.
/// Watch -> phone:  {"cmd": "start" | "stop" | "ping", "t": ms}
/// Phone -> watch:  {"type": "state" | "transcript" | "error", "text": String}
@MainActor
final class Coordinator: ObservableObject {
    /// The URL baked in at build time (AGENTFLOW_SERVER_URL build setting; not a secret) wins whenever
    /// it differs from the one baked into the previous build, so a rebuild for a new tunnel needs no
    /// typing. Otherwise a URL the user typed in the app is kept.
    @Published var serverURL: String = {
        let d = UserDefaults.standard
        let raw = Bundle.main.object(forInfoDictionaryKey: "AgentFlowDefaultServerURL") as? String ?? ""
        let baked = raw.hasPrefix("https://") ? raw : ""
        if !baked.isEmpty && baked != d.string(forKey: "bakedServerURL") {
            d.set(baked, forKey: "bakedServerURL")
            d.set(baked, forKey: "serverURL")
            return baked
        }
        if let saved = d.string(forKey: "serverURL"), !saved.isEmpty { return saved }
        return baked
    }() {
        didSet { UserDefaults.standard.set(serverURL, forKey: "serverURL"); backend.baseURL = URL(string: serverURL) }
    }
    @Published var watchStatus = "No watch selected"
    @Published var pairingCode: String?
    @Published var isPaired = false
    @Published var isRecording = false
    /// Armed mode (ADR 0003): the mic session runs in the background so the watch works
    /// with the phone locked. `keepArmed` is the user's choice and survives relaunches;
    /// `isArmed` is whether it is actually running right now.
    /// On by default: the app arms itself whenever it is opened, unless the user switched it off.
    @Published var keepArmed = UserDefaults.standard.object(forKey: "keepArmed") as? Bool ?? true {
        didSet { UserDefaults.standard.set(keepArmed, forKey: "keepArmed") }
    }
    @Published var isArmed = false
    @Published var armNote = ""
    @Published var lastTranscript = ""
    @Published var log: [String] = []

    private let link = WatchLink()
    private let recorder = Recorder()
    private let armedMic = ArmedMic()
    /// The capture in progress uses the armed mic (else the foreground-only Recorder).
    private var usingArmed = false
    private let backend = BackendClient()
    private var stopRequestedAt: Date?
    /// Thoughts library (ADR 0004): every finished capture is saved here.
    private let thoughts: ModelContext
    let queue: UploadQueue
    /// The capture the watch is reviewing; Save / Ask / Redo apply to it.
    private var lastThought: Thought?
    @Published var waitingCount = 0

    init(thoughts: ModelContext) {
        self.thoughts = thoughts
        queue = UploadQueue(context: thoughts, backend: backend)
        // A capture still "transcribing" at launch was cut off when the app last closed.
        let stuck = Thought.Status.transcribing.rawValue
        if let left = try? thoughts.fetch(FetchDescriptor<Thought>(predicate: #Predicate { $0.statusRaw == stuck })) {
            for t in left { t.status = .failed; t.errorMessage = "App closed before the text came back." }
            try? thoughts.save()
        }
        backend.baseURL = URL(string: serverURL)
        isPaired = backend.token != nil
        link.onStatus = { [weak self] s in
            DiagLog.write("watch link: \(s)")
            Task { @MainActor in self?.watchStatus = s }
        }
        // Heartbeat while running: if these stop, iOS suspended or closed the app.
        heartbeat = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                DiagLog.write("heartbeat: armed=\(self.isArmed) wanted=\(self.keepArmed) state=\(UIApplication.shared.applicationState.rawValue)")
            }
        }
        link.onMessage = { [weak self] m in Task { @MainActor in self?.handleWatch(m) } }
        link.restore()
        queue.log = { [weak self] line in self?.append(line) }
        queue.onWaitingChanged = { [weak self] n in self?.waitingChanged(n) }
        waitingCount = queue.waitingCount
        queue.kick()
        recorder.onAutoStop = { [weak self] in
            Task { @MainActor in self?.append("30 s limit reached"); self?.stop() }
        }
        armedMic.onAutoStop = { [weak self] in
            Task { @MainActor in self?.append("30 s limit reached"); self?.stop() }
        }
        armedMic.onStateChange = { [weak self] armed, reason in
            Task { @MainActor in self?.armedStateChanged(armed, reason) }
        }
        recorder.requestPermission { [weak self] ok in
            guard let self else { return }
            if !ok { self.append("Microphone permission denied"); return }
            if self.keepArmed && UIApplication.shared.applicationState == .active { self.arm() }
        }
        // iOS only lets the mic start while the app is active, so arm on every activation,
        // including the first launch (SwiftUI's scenePhase change isn't sent reliably then).
        activeObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in Task { @MainActor in self?.appBecameActive() } }
    }
    private var activeObserver: NSObjectProtocol?
    private var heartbeat: Timer?

    // MARK: Armed mode

    func setArmed(_ on: Bool) {
        keepArmed = on
        if on { arm() } else {
            if usingArmed && isRecording { cancelRecording() }
            armedMic.disarm(); isArmed = false; armNote = "Off"; append("Mic disarmed")
        }
    }

    /// Call when the app comes to the foreground: the only moment iOS lets us (re)start the mic.
    func appBecameActive() {
        queue.kick()
        if waitingCount > 0 { sendWaiting(waitingCount, force: true) }
        guard keepArmed, !armedMic.isArmed else { return }
        arm()
    }

    private func waitingChanged(_ n: Int) {
        waitingCount = n
        // During the capture the watch is waiting on, its outcome message carries the count.
        if !liveCapture { sendWaiting(n) }
    }
    private var liveCapture = false

    /// Connect IQ messages go one at a time (~1.1 s each with the app in the background),
    /// so only tell the watch when the count actually changes; otherwise it delays the transcript.
    private var lastSentWaiting = 0
    private func sendWaiting(_ n: Int, force: Bool = false) {
        guard force || n != lastSentWaiting else { return }
        lastSentWaiting = n
        link.send(["type": "state", "text": "waiting", "n": n])
    }

    private func arm() {
        do {
            if armedMic.isArmed { return }
            try armedMic.arm()
            isArmed = true
            armNote = "Armed. You can lock your phone."
            append("Mic armed")
        } catch {
            isArmed = false
            armNote = "Couldn't arm: \(error.localizedDescription)"
            append("Arm failed: \(error.localizedDescription)")
        }
    }

    private func armedStateChanged(_ armed: Bool, _ reason: String) {
        isArmed = armed
        append(reason)
        if armed { armNote = "Armed. You can lock your phone."; return }
        armNote = "Paused: \(reason). Open this app to re-arm."
        if usingArmed && isRecording {   // the capture was lost with the mic
            isRecording = false
            usingArmed = false
            reportError("Mic interrupted", watchText: "Phone mic was interrupted. Try again.")
        }
    }

    func handleOpenURL(_ url: URL) { link.handleOpenURL(url) }
    func selectWatch() { link.showDeviceSelection() }

    // MARK: Pairing (same server-confirmed flow as the watch)

    func pair() {
        Task {
            do {
                let p = try await backend.startPairing(label: "iphone")
                pairingCode = p.code
                append("Confirm code \(p.code) on the server")
                for _ in 0..<100 {
                    try await Task.sleep(nanoseconds: 3_000_000_000)
                    if try await backend.claim(p) { isPaired = true; pairingCode = nil; append("Paired"); return }
                }
                append("Pairing timed out")
            } catch { append("Pairing failed: \(error.localizedDescription)") }
            pairingCode = nil
        }
    }

    func unpair() { backend.token = nil; isPaired = false }

    // MARK: Push-to-talk

    func toggleRecording() { isRecording ? stop() : start() }

    private func handleWatch(_ m: [String: Any]) {
        switch m["cmd"] as? String {
        case "start": append("watch: start"); start()
        case "stop": append("watch: stop"); stop(fromWatch: true)
        case "cancel": append("watch: cancel"); cancelRecording()
        case "ping": append("watch: ping"); link.send(["type": "state", "text": "pong", "n": waitingCount])
        case "dest": setDestination(m["d"] as? String)
        case "redo": dropLastThought()
        default: append("watch: unknown message")
        }
    }

    private func start() {
        guard !isRecording else { return }
        guard isPaired else { reportError("Phone not paired"); return }
        do {
            if armedMic.isArmed {
                try armedMic.beginCapture()
                usingArmed = true
            } else if UIApplication.shared.applicationState == .active {
                try recorder.start()
                usingArmed = false
            } else {
                // iOS won't start the mic from the background (ADR 0003).
                reportError("Not armed and app in background",
                            watchText: "Phone mic not armed. Open the iPhone app.")
                return
            }
            backend.warmUp()
            isRecording = true
            link.send(["type": "state", "text": "recording"])
            append("Recording…")
        } catch { reportError("Mic: \(error.localizedDescription)") }
    }

    /// Review on the watch: Save (note) or Ask (an agent). Sending is still a preview until Phase 3.
    private func setDestination(_ raw: String?) {
        guard let t = lastThought, let raw, let d = Thought.Destination(rawValue: raw) else { return }
        t.destination = d
        try? thoughts.save()
        append("watch: \(d == .note ? "saved as a note" : "ask \(d.label)")")
    }

    /// Review on the watch: Redo throws this capture away before recording again.
    private func dropLastThought() {
        guard let t = lastThought, t.status == .saved else { return }
        queue.forget(t)
        thoughts.delete(t)
        try? thoughts.save()
        lastThought = nil
        append("watch: redo, last capture removed")
    }

    /// Watch pressed Back while recording: stop and throw the audio away, no upload.
    private func cancelRecording() {
        guard isRecording else { return }
        isRecording = false
        if usingArmed { armedMic.cancelCapture() } else { _ = try? recorder.stop() }
        link.send(["type": "state", "text": "cancelled"])
        append("Recording cancelled")
    }

    /// `fromWatch`: the watch already shows "Transcribing" by itself, so don't send it a
    /// "transcribing" message; Connect IQ messages go one at a time and the transcript
    /// would have to wait behind it (seen as ~2.8 s phone→watch in the diagnostics log).
    private func stop(fromWatch: Bool = false) {
        guard isRecording else { return }
        isRecording = false
        stopRequestedAt = Date()
        let audio: Data, duration: TimeInterval
        do { (audio, duration) = try usingArmed ? armedMic.endCapture() : recorder.stop() } catch { reportError(error.localizedDescription); return }
        append(String(format: "Uploading %d B (%.1fs)", audio.count, duration))
        if !fromWatch { link.send(["type": "state", "text": "transcribing"]) }
        let thought = Thought(source: "iPhone mic", durationSeconds: duration)
        thoughts.insert(thought)
        try? thoughts.save()
        lastThought = thought
        Task {
            liveCapture = true
            let outcome = await queue.captureFinished(thought, audio: audio)
            liveCapture = false
            switch outcome {
            case .transcript(let text):
                lastTranscript = text
                if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { lastThought = nil }
                let ms = Int(Date().timeIntervalSince(stopRequestedAt ?? Date()) * 1000)
                append("stop→transcript \(ms) ms")
                // Keep watch messages small; the SDK asks for minimal message sizes.
                link.send(["type": "transcript", "text": String(text.prefix(400))]) { [weak self] res in
                    Task { @MainActor in self?.append("sent to watch: \(res)") }
                }
            case .queued:
                append("No signal: capture kept on the phone, will send later")
                lastSentWaiting = queue.waitingCount
                link.send(["type": "state", "text": "queued", "n": lastSentWaiting])
            case .failed(let message):
                reportError("Upload failed: \(message)", watchText: message)
            }
            if case .queued = outcome {} else { sendWaiting(queue.waitingCount) }  // no-op unless it changed
        }
    }

    /// Plain words for the watch screen; the technical detail stays in the phone log.
    static func watchMessage(for error: Error) -> String {
        if let e = error as? APIError {
            switch e.status {
            case 401, 403: return "Phone not paired with the server. Pair again in the iPhone app."
            case 413: return "Recording too long. Try a shorter one."
            case 429: return "Too many tries. Wait a minute."
            case 502, 503, 504, 530: return "Server not reachable. Is your computer on?"
            default: return "Server error. Try again."
            }
        }
        if let e = error as? URLError {
            switch e.code {
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed:
                return "Phone has no internet."
            case .timedOut: return "Server took too long. Try again."
            case .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed:
                return "Server not reachable. Is your computer on?"
            default: break
            }
        }
        return "Upload failed. Try again."
    }

    private func reportError(_ text: String, watchText: String? = nil) {
        append(text)
        link.send(["type": "error", "text": String((watchText ?? text).prefix(120))])
    }

    private func append(_ line: String) {
        if !line.hasPrefix("Confirm code") { DiagLog.write(line) }   // pairing codes stay out of the file
        let ts = Date().formatted(date: .omitted, time: .standard)
        log.append("\(ts) \(line)")
        if log.count > 50 { log.removeFirst(log.count - 50) }
    }
}
