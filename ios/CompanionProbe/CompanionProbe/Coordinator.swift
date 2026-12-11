import Foundation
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
    @Published var lastTranscript = ""
    @Published var log: [String] = []

    private let link = WatchLink()
    private let recorder = Recorder()
    private let backend = BackendClient()
    private var stopRequestedAt: Date?

    init() {
        backend.baseURL = URL(string: serverURL)
        isPaired = backend.token != nil
        link.onStatus = { [weak self] s in Task { @MainActor in self?.watchStatus = s } }
        link.onMessage = { [weak self] m in Task { @MainActor in self?.handleWatch(m) } }
        link.restore()
        recorder.onAutoStop = { [weak self] in
            Task { @MainActor in self?.append("30 s limit reached"); self?.stop() }
        }
        recorder.requestPermission { [weak self] ok in
            if !ok { self?.append("Microphone permission denied") }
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
        case "stop": append("watch: stop"); stop()
        case "cancel": append("watch: cancel"); cancelRecording()
        case "ping": append("watch: ping"); link.send(["type": "state", "text": "pong"])
        default: append("watch: unknown message")
        }
    }

    private func start() {
        guard !isRecording else { return }
        guard isPaired else { reportError("Phone not paired"); return }
        do {
            try recorder.start()
            isRecording = true
            link.send(["type": "state", "text": "recording"])
            append("Recording…")
        } catch { reportError("Mic: \(error.localizedDescription)") }
    }

    /// Watch pressed Back while recording: stop and throw the audio away, no upload.
    private func cancelRecording() {
        guard isRecording else { return }
        isRecording = false
        _ = try? recorder.stop()
        link.send(["type": "state", "text": "cancelled"])
        append("Recording cancelled")
    }

    private func stop() {
        guard isRecording else { return }
        isRecording = false
        stopRequestedAt = Date()
        let audio: Data, duration: TimeInterval
        do { (audio, duration) = try recorder.stop() } catch { reportError(error.localizedDescription); return }
        append(String(format: "Uploading %d B (%.1fs)", audio.count, duration))
        link.send(["type": "state", "text": "transcribing"])
        Task {
            do {
                let r = try await backend.uploadAndTranscribe(audio, clientDuration: duration)
                let text = r.transcript ?? ""
                lastTranscript = text
                let ms = Int(Date().timeIntervalSince(stopRequestedAt ?? Date()) * 1000)
                append("stop→transcript \(ms) ms")
                // Keep watch messages small; the SDK asks for minimal message sizes.
                link.send(["type": "transcript", "text": String(text.prefix(400))]) { [weak self] res in
                    Task { @MainActor in self?.append("sent to watch: \(res)") }
                }
            } catch { reportError("Upload: \(error.localizedDescription)", watchText: Self.watchMessage(for: error)) }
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
        let ts = Date().formatted(date: .omitted, time: .standard)
        log.append("\(ts) \(line)")
        if log.count > 50 { log.removeFirst(log.count - 50) }
    }
}
