// Client for the AgentFlow v0 API (protocol/openapi.v0.json).
import Foundation
import Security

struct APIError: LocalizedError {
    let status: Int
    let body: String
    var errorDescription: String? { "HTTP \(status): \(body.prefix(200))" }
}

final class BackendClient {
    static let maxChunkBytes = 60 * 1024  // server limit is 64 KB

    var baseURL: URL?
    private let session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 30
        return URLSession(configuration: cfg)
    }()

    var token: String? {
        get { Keychain.read("deviceToken") }
        set { newValue == nil ? Keychain.delete("deviceToken") : Keychain.write("deviceToken", newValue!) }
    }

    // MARK: Pairing

    struct PairingStart: Decodable { let pairing_id: String; let code: String; let claim_secret: String; let expires_in_s: Int }

    func startPairing(label: String) async throws -> PairingStart {
        try await json("POST", "/v0/pairing/start", body: ["device_label": label, "device_model": "iphone-companion"], auth: false)
    }

    /// Returns true once paired (token stored), false while still pending.
    func claim(_ p: PairingStart) async throws -> Bool {
        struct Claim: Decodable { let status: String; let token: String? }
        let r: Claim = try await json("POST", "/v0/pairing/claim", body: ["pairing_id": p.pairing_id, "claim_secret": p.claim_secret], auth: false)
        if r.status == "paired", let t = r.token { token = t; return true }
        return false
    }

    // MARK: Recording upload

    struct Recording: Decodable {
        let id: String; let status: String; let transcript: String?; let duration_s: Double?
        /// The server already forgot the text (ADR 0007).
        let transcript_erased: Bool?
        /// Phase 2 (ADR 0011): tidied copy, kept apart from `transcript` (the original).
        let cleaned: String?
        let cleanup: String?
    }

    /// `idempotencyKey` must stay the same across retries of one capture: the server then
    /// returns the same recording, so a retry never makes a duplicate, and one that already
    /// finished comes straight back with its transcript.
    func uploadAndTranscribe(_ audio: Data, clientDuration: TimeInterval,
                             idempotencyKey: String = UUID().uuidString) async throws -> Recording {
        var create: [String: Any] = [
            "source": "phone", "container": "m4a", "codec": "aac", "sample_rate": 16000, "channels": 1,
        ]
        let words = WordList.current
        if !words.isEmpty { create["vocabulary"] = words }
        let rec: Recording = try await json("POST", "/v0/recordings", body: create,
                                            extraHeaders: ["Idempotency-Key": idempotencyKey])
        if rec.status == "completed" {
            // Finished earlier but its text was already erased (the phone acknowledged it, or
            // 24 h passed): upload the clip again as a new recording rather than return nothing.
            if rec.transcript_erased == true && !idempotencyKey.hasSuffix("-r") {
                return try await uploadAndTranscribe(audio, clientDuration: clientDuration,
                                                     idempotencyKey: idempotencyKey + "-r")
            }
            return rec
        }
        if rec.status == "failed" { throw APIError(status: 422, body: "transcription_failed") }

        var seq = 0
        var offset = 0
        while offset < audio.count {
            let end = min(offset + Self.maxChunkBytes, audio.count)
            try await putChunk(rec.id, seq: seq, data: audio.subdata(in: offset..<end))
            offset = end
            seq += 1
        }
        return try await json("POST", "/v0/recordings/\(rec.id)/complete", body: [
            "chunk_count": seq, "total_bytes": audio.count, "client_duration_s": clientDuration,
            "client_meta": ["track": "B", "recorder": "AVAudioRecorder"],
        ])
    }

    private func putChunk(_ id: String, seq: Int, data: Data) async throws {
        var lastError: Error?
        for _ in 0..<3 {  // 1 try + 2 bounded retries; identical replays are idempotent server-side
            do {
                var req = try request("PUT", "/v0/recordings/\(id)/chunks/\(seq)")
                req.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
                req.httpBody = data
                let (body, resp) = try await session.data(for: req)
                try check(resp, body)
                return
            } catch let e as APIError where (400..<500).contains(e.status) {
                throw e  // client errors will not succeed on retry
            } catch {
                lastError = error
            }
        }
        throw lastError!
    }

    // MARK: Agent tasks (Phase 3, ADR 0008)

    struct AgentTask: Decodable {
        let id: String
        let status: String          // queued | running | awaiting_approval | completed | failed | cancelled
        let summary: String?
        let answer: String?
        let error: String?
        let model: String?
        let is_mock: Bool?
        let step: String?
        let cost_usd: Double?
        let approval: PendingApproval?
        let project: String?        // Claude Code: the Mac folder it runs in (ADR 0027)
        var finished: Bool { ["completed", "failed", "cancelled"].contains(status) }
    }

    struct PendingApproval: Decodable {
        let id: String
        let tool: String
        let title: String?
        let detail: String?
        let expires_in_s: Int?
        /// Phase 5 (ADR 0012): needs "Are you sure?" on the watch; can't be always-allowed.
        let risky: Bool?
        let can_always: Bool?
    }

    /// Answers a Claude Code permission prompt (Phase 4, ADR 0009). decision: allow | deny |
    /// always; `sure` is the watch's "Are you sure?" for risky commands.
    func decide(taskID: String, approvalID: String, decision: String, sure: Bool) async throws {
        struct R: Decodable { let status: String }
        let _: R = try await json("POST", "/v0/tasks/\(taskID)/approvals/\(approvalID)",
                                  body: ["decision": decision, "sure": sure])
    }

    /// Asks an agent. The idempotency key makes a retried request the same task (never billed twice).
    func createTask(agent: String, prompt: String, key: String, recordingID: String?,
                    project: String? = nil) async throws -> AgentTask {
        var body: [String: Any] = ["agent": agent, "prompt": prompt]
        if let recordingID { body["recording_id"] = recordingID }
        if let project { body["project"] = project }
        return try await json("POST", "/v0/tasks", body: body, extraHeaders: ["Idempotency-Key": key])
    }

    /// ADR 0027: the folders Claude Code may use on this account's Mac (the first is the default).
    func macProjects() async throws -> [String] {
        struct R: Decodable { let online: Bool; let projects: [String] }
        var req = try request("GET", "/v0/tasks/projects")
        req.timeoutInterval = 15
        let (data, resp) = try await session.data(for: req)
        try check(resp, data)
        return try JSONDecoder().decode(R.self, from: data).projects
    }

    func getTask(_ id: String) async throws -> AgentTask {
        var req = try request("GET", "/v0/tasks/\(id)")
        req.timeoutInterval = 15
        let (data, resp) = try await session.data(for: req)
        try check(resp, data)
        return try JSONDecoder().decode(AgentTask.self, from: data)
    }

    func cancelTask(_ id: String) async {
        _ = try? await json("POST", "/v0/tasks/\(id)/cancel", body: [:]) as AgentTask
    }

    /// The answer is stored on the phone: the server erases the question and answer (ADR 0007).
    func ackTask(_ id: String) async {
        for _ in 0..<2 {
            if (try? await json("POST", "/v0/tasks/\(id)/ack", body: [:]) as AgentTask) != nil { return }
        }
    }

    // MARK: Plumbing

    /// Tells the server the transcript is stored on the phone, so it erases its copy (ADR 0007).
    /// Best effort: if this never arrives, the server erases it after 24 h anyway.
    func ack(_ recordingID: String) async {
        for _ in 0..<2 {
            if (try? await json("POST", "/v0/recordings/\(recordingID)/ack", body: [:]) as Recording) != nil { return }
        }
    }

    /// Opens (or keeps warm) the HTTPS connection while the user is still speaking, so the
    /// upload doesn't pay for a fresh TLS handshake after stop. No auth, no data.
    func warmUp() {
        guard let base = baseURL else { return }
        var req = URLRequest(url: base.appendingPathComponent("healthz"))
        req.timeoutInterval = 10
        session.dataTask(with: req).resume()
    }

    func request(_ method: String, _ path: String, auth: Bool = true) throws -> URLRequest {
        guard let base = baseURL, base.scheme == "https" else { throw APIError(status: 0, body: "Server URL must be https://") }
        var req = URLRequest(url: base.appendingPathComponent(path))
        req.httpMethod = method
        if auth {
            guard let t = token else { throw APIError(status: 0, body: "Not paired") }
            req.setValue("Bearer \(t)", forHTTPHeaderField: "Authorization")
        }
        return req
    }

    func json<T: Decodable>(_ method: String, _ path: String, body: [String: Any],
                                    auth: Bool = true, extraHeaders: [String: String] = [:]) async throws -> T {
        var req = try request(method, path, auth: auth)
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        extraHeaders.forEach { req.setValue($1, forHTTPHeaderField: $0) }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await session.data(for: req)
        try check(resp, data)
        return try JSONDecoder().decode(T.self, from: data)
    }

    func check(_ resp: URLResponse, _ data: Data) throws {
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            throw APIError(status: status, body: String(decoding: data, as: UTF8.self))
        }
    }
}

/// Minimal Keychain wrapper: the device token never goes to UserDefaults.
enum Keychain {
    private static func query(_ key: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "agentflow.companion",
         kSecAttrAccount as String: key]
    }

    static func write(_ key: String, _ value: String) {
        delete(key)
        var q = query(key)
        q[kSecValueData as String] = Data(value.utf8)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(q as CFDictionary, nil)
    }

    static func read(_ key: String) -> String? {
        var q = query(key)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(decoding: d, as: UTF8.self)
    }

    static func delete(_ key: String) {
        SecItemDelete(query(key) as CFDictionary)
    }
}
