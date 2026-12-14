// Webhooks (docs/adr/0018-phone-webhooks.md): the phone sends each saved Thought, and each agent
// result, to a web address the user chooses. Sent by the phone, never the server, so the
// AgentFlow server never stores the words. Standard Webhooks signing (standardwebhooks.com),
// bounded retries, HTTPS only, redirects refused.
import CryptoKit
import Foundation

@MainActor
final class Webhooks: ObservableObject {
    static let shared = Webhooks()

    enum Kind: String, CaseIterable, Identifiable {
        case notes, asks, results
        var id: String { rawValue }
        var label: String {
            switch self {
            case .notes: return "Saved thoughts"
            case .asks: return "Sent to Claude, Claude Code, Mac or Notion"
            case .results: return "Agent results"
            }
        }
    }

    struct Delivery: Codable {
        var id: String          // webhook-id: the same on every retry, so receivers can dedupe
        var type: String
        var body: Data
        var attempts = 0
        var nextAt = Date()
        var createdAt = Date()
    }

    static let maxQueued = 100
    static let maxAttempts = 8
    static let keepFor: TimeInterval = 3 * 86400
    /// Wait before each retry: 30 s, 2 min, 10 min, 30 min, 2 h, 6 h, 12 h (about a day in all).
    static let backoff: [TimeInterval] = [30, 120, 600, 1800, 7200, 21600, 43200]

    @Published private(set) var url: String? = Keychain.read("webhookURL")
    @Published var lastResult: String? = UserDefaults.standard.string(forKey: "webhookLast")
    @Published private(set) var pending = 0

    private var queue: [Delivery] = []
    private var sending = false
    private var timer: Timer?
    private let session: URLSession
    private let file: URL

    private init() {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 15
        cfg.httpCookieStorage = nil
        session = URLSession(configuration: cfg, delegate: NoRedirects(), delegateQueue: nil)
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        var f = base.appendingPathComponent("webhook-queue.json")
        var v = URLResourceValues()
        v.isExcludedFromBackup = true
        try? f.setResourceValues(v)
        file = f
        if let data = try? Data(contentsOf: file), let q = try? JSONDecoder().decode([Delivery].self, from: data) {
            queue = q
        }
        pending = queue.count
    }

    // MARK: Settings

    var enabled: Bool { url != nil && UserDefaults.standard.object(forKey: "webhookOff") == nil }
    func isOn(_ k: Kind) -> Bool { !UserDefaults.standard.bool(forKey: "webhookSkip.\(k.rawValue)") }
    func set(_ k: Kind, _ on: Bool) { UserDefaults.standard.set(!on, forKey: "webhookSkip.\(k.rawValue)"); objectWillChange.send() }
    func setEnabled(_ on: Bool) {
        if on { UserDefaults.standard.removeObject(forKey: "webhookOff") } else { UserDefaults.standard.set(true, forKey: "webhookOff") }
        objectWillChange.send()
    }

    /// Only https://, and never a plain IP or localhost: deliveries carry what the user said.
    static func validate(_ s: String) -> String? {
        guard let u = URL(string: s.trimmingCharacters(in: .whitespaces)), u.scheme == "https",
              let host = u.host, host.contains("."), host != "localhost" else {
            return "Enter a full https:// address."
        }
        return nil
    }

    func save(url s: String) {
        Keychain.write("webhookURL", s.trimmingCharacters(in: .whitespaces))
        if secret == nil { newSecret() }
        url = Keychain.read("webhookURL")
        setEnabled(true)
    }

    func remove() {
        Keychain.delete("webhookURL")
        Keychain.delete("webhookSecret")
        url = nil
        queue = []
        persist()
        record(nil)
    }

    /// whsec_ + base64 of 24 random bytes, as Standard Webhooks receivers expect.
    var secret: String? { Keychain.read("webhookSecret") }
    func newSecret() {
        var bytes = [UInt8](repeating: 0, count: 24)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        Keychain.write("webhookSecret", "whsec_" + Data(bytes).base64EncodedString())
        objectWillChange.send()
    }

    // MARK: Events

    /// The user chose where a Thought goes (Save or Ask on the watch), or a waiting capture
    /// arrived later with no Review.
    func thoughtSaved(_ t: Thought) {
        let kind: Kind = t.destination == .note ? .notes : .asks
        guard enabled, isOn(kind), !t.displayText.isEmpty else { return }
        enqueue(type: "thought.saved", id: "thought-\(t.id.uuidString)", data: thoughtData(t),
                text: t.destination == .note ? "🎙 \(t.displayText)" : "🎙 → \(t.destination.label): \(t.displayText)")
    }

    func agentResult(_ t: Thought, ok: Bool) {
        guard enabled, isOn(.results) else { return }
        var d = thoughtData(t)
        d["ok"] = ok
        d["result"] = ok ? t.result : nil
        d["error"] = ok ? nil : t.askError
        d["model"] = t.answerModel
        d["cost_usd"] = t.costUSD
        let line = ok ? (t.result ?? "Done") : "Failed: \(t.askError ?? "")"
        enqueue(type: "agent.result", id: "result-\(t.id.uuidString)-\(t.taskID ?? "direct")", data: d,
                text: "\(t.destination.label): \(String(line.prefix(600)))")
    }

    func sendTest() {
        guard url != nil else { return }
        enqueue(type: "test", id: "test-\(UUID().uuidString)",
                data: ["message": "Test from AgentFlow. Webhooks are working."],
                text: "✅ Test from AgentFlow. Webhooks are working.", force: true)
    }

    private func thoughtData(_ t: Thought) -> [String: Any?] {
        let iso = ISO8601DateFormatter()
        return ["thought_id": t.id.uuidString, "created_at": iso.string(from: t.createdAt),
                "source": t.source, "duration_s": t.durationSeconds,
                "destination": ["note": "note", "claude": "claude", "claudeCode": "claude_code", "mac": "mac", "notion": "notion", "reminder": "reminder"][t.destination.rawValue] ?? "note",
                "text": t.displayText, "original": t.originalTranscript, "cleaned": t.cleanedText]
    }

    // MARK: Delivery

    private func enqueue(type: String, id: String, data: [String: Any?], text: String, force: Bool = false) {
        if DemoMode.active { return }                        // sample data never leaves the phone
        guard force || enabled else { return }
        let clean = data.compactMapValues { $0 }
        let payload: [String: Any] = ["type": type, "timestamp": ISO8601DateFormatter().string(from: Date()),
                                      "data": clean,
                                      "text": text]          // top-level text: Slack and similar show it as is
        guard let body = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]) else { return }
        let msgID = "msg_" + id.replacingOccurrences(of: "-", with: "")
        queue.removeAll { $0.id == msgID }
        queue.append(Delivery(id: msgID, type: type, body: body))
        if queue.count > Self.maxQueued { queue.removeFirst(queue.count - Self.maxQueued) }
        persist()
        kick()
    }

    /// Send whatever is due. Safe to call any time (app opened, network back, timer).
    func kick() {
        guard !sending else { return }
        sending = true
        Task {
            await drain()
            sending = false
            scheduleNext()
        }
    }

    private func drain() async {
        queue.removeAll { Date().timeIntervalSince($0.createdAt) > Self.keepFor }
        while let i = queue.firstIndex(where: { $0.nextAt <= Date() }) {
            guard let u = url.flatMap(URL.init(string:)), let secret else { queue = []; break }
            var d = queue[i]
            d.attempts += 1
            let outcome = await post(d, to: u, secret: secret)
            guard let j = queue.firstIndex(where: { $0.id == d.id }) else { continue }
            switch outcome {
            case .delivered(let code):
                queue.remove(at: j)
                record("Delivered \(d.type) (HTTP \(code))")
            case .retry(let why) where d.attempts < Self.maxAttempts:
                d.nextAt = Date().addingTimeInterval(Self.backoff[min(d.attempts - 1, Self.backoff.count - 1)])
                queue[j] = d
                record("Retrying \(d.type): \(why)")
            case .retry(let why), .giveUp(let why):
                queue.remove(at: j)
                record("Not delivered \(d.type): \(why)")
            }
            persist()
        }
        persist()
    }

    private enum Outcome { case delivered(Int), retry(String), giveUp(String) }

    private func post(_ d: Delivery, to url: URL, secret: String) async -> Outcome {
        let ts = String(Int(Date().timeIntervalSince1970))
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.httpBody = d.body
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("AgentFlow-Webhooks/1", forHTTPHeaderField: "User-Agent")
        req.setValue(d.id, forHTTPHeaderField: "webhook-id")
        req.setValue(ts, forHTTPHeaderField: "webhook-timestamp")
        req.setValue(Self.sign(secret: secret, id: d.id, timestamp: ts, body: d.body), forHTTPHeaderField: "webhook-signature")
        do {
            let (_, resp) = try await session.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if (200..<300).contains(code) { return .delivered(code) }
            if code == 408 || code == 429 || code >= 500 { return .retry("HTTP \(code)") }
            if (300..<400).contains(code) { return .giveUp("the address redirects (HTTP \(code)); use the final address") }
            return .giveUp("HTTP \(code). Check the address")
        } catch {
            return .retry((error as? URLError).map { "no connection (\($0.code.rawValue))" } ?? "no connection")
        }
    }

    /// Standard Webhooks: v1,base64(HMAC-SHA256(key, "id.timestamp.body")), key = base64 part of whsec_.
    nonisolated static func sign(secret: String, id: String, timestamp: String, body: Data) -> String {
        let b64 = secret.hasPrefix("whsec_") ? String(secret.dropFirst(6)) : secret
        let key = SymmetricKey(data: Data(base64Encoded: b64) ?? Data(b64.utf8))
        var msg = Data("\(id).\(timestamp).".utf8)
        msg.append(body)
        let mac = HMAC<SHA256>.authenticationCode(for: msg, using: key)
        return "v1," + Data(mac).base64EncodedString()
    }

    private func scheduleNext() {
        timer?.invalidate()
        guard let next = queue.map(\.nextAt).min() else { return }
        timer = Timer.scheduledTimer(withTimeInterval: max(next.timeIntervalSinceNow, 1), repeats: false) { _ in
            Task { @MainActor in Webhooks.shared.kick() }
        }
    }

    private func persist() {
        pending = queue.count
        if let data = try? JSONEncoder().encode(queue) {
            try? data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
    }

    private func record(_ s: String?) {
        let line = s.map { "\($0) · \(Date().formatted(date: .omitted, time: .shortened))" }
        lastResult = line
        UserDefaults.standard.set(line, forKey: "webhookLast")
    }
}

/// Deliveries never follow redirects: a redirect could send what the user said somewhere else.
private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? { nil }
}
