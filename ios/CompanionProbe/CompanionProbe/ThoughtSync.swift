// Sync Thoughts (docs/adr/0020-mcp-server.md): opt-in. While on, each saved thought (and the
// agent's answer, when one arrives) is copied to the AgentFlow server, so AI apps the person
// connected over MCP can search it. Turning it off deletes every copy on the server.
import Foundation
import SwiftData

@MainActor
final class ThoughtSync: ObservableObject {
    static let shared = ThoughtSync()

    var backend: BackendClient?
    var context: ModelContext?

    @Published private(set) var on = UserDefaults.standard.bool(forKey: "syncThoughts")
    @Published private(set) var progress: String?
    @Published private(set) var lastError: String?
    /// ADR 0022: connected AI apps may add notes (server is the truth).
    @Published private(set) var aiNotes = UserDefaults.standard.bool(forKey: "syncAINotes")
    private var pulling = false

    private var pendingUp = Set(UserDefaults.standard.stringArray(forKey: "syncPendingUp") ?? [])
    private var pendingDelete = Set(UserDefaults.standard.stringArray(forKey: "syncPendingDelete") ?? [])
    private var busy = false
    static let maxUpload = 2000

    // MARK: Switch

    func setOn(_ want: Bool) async {
        guard let backend else { lastError = "Sign in first."; return }
        lastError = nil
        do {
            struct R: Decodable { let on: Bool }
            let r: R = try await backend.json("PUT", "/v0/sync", body: ["on": want])
            set(r.on)
            if r.on { await uploadAll() } else { pendingUp = []; pendingDelete = []; save() }
        } catch {
            lastError = message(error)
        }
    }

    /// The server is the truth (another phone on the same account may have changed it).
    func refresh() async {
        guard let backend, backend.accountID != nil else { return }
        struct R: Decodable { let on: Bool; let count: Int; let ai_notes: Bool? }
        guard let req = try? backend.request("GET", "/v0/sync"),
              let (data, resp) = try? await URLSession.shared.data(for: req),
              (try? backend.check(resp, data)) != nil,
              let r = try? JSONDecoder().decode(R.self, from: data) else { return }
        set(r.on)
        setAI(r.ai_notes ?? false)
        if r.on { progress = "\(r.count) thoughts on the server" }
        if aiNotes { await pullInbox() }
    }

    // MARK: Notes added by AI apps (ADR 0022)

    func setAINotes(_ want: Bool) async {
        guard let backend else { return }
        struct R: Decodable { let ai_notes: Bool }
        do {
            let r: R = try await backend.json("PUT", "/v0/sync/ai-notes", body: ["on": want])
            setAI(r.ai_notes)
            lastError = nil
        } catch {
            lastError = message(error)
        }
    }

    private func setAI(_ v: Bool) {
        aiNotes = v
        UserDefaults.standard.set(v, forKey: "syncAINotes")
    }

    /// Take in notes AI apps added: each becomes a saved thought on this phone, then is acknowledged.
    func pullInbox() async {
        guard on, aiNotes, !pulling, !DemoMode.active, let backend, let context else { return }
        pulling = true
        defer { pulling = false }
        struct Item: Decodable { let thought_id: String; let created_at: String; let text: String; let origin: String? }
        struct Box: Decodable { let thoughts: [Item] }
        struct Ack: Decodable { let acked: Int }
        guard let req = try? backend.request("GET", "/v0/thoughts/inbox"),
              let (data, resp) = try? await URLSession.shared.data(for: req),
              (try? backend.check(resp, data)) != nil,
              let box = try? JSONDecoder().decode(Box.self, from: data), !box.thoughts.isEmpty else { return }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var taken: [String] = []
        for item in box.thoughts {
            guard let id = UUID(uuidString: item.thought_id) else { continue }
            let existing = FetchDescriptor<Thought>(predicate: #Predicate { $0.id == id })
            if (try? context.fetchCount(existing)) ?? 0 == 0 {
                let name = item.origin ?? "an AI app"
                let t = Thought(source: "Added by \(name)", durationSeconds: 0)
                t.id = id
                t.createdAt = iso.date(from: item.created_at) ?? ISO8601DateFormatter().date(from: item.created_at) ?? Date()
                t.originalTranscript = item.text
                t.status = .saved
                t.addedBy = name
                context.insert(t)
            }
            taken.append(item.thought_id)
        }
        do { try context.save() } catch { DiagLog.write("sync: couldn't save added notes"); return }
        let r: Ack? = try? await backend.json("POST", "/v0/thoughts/inbox/ack", body: ["ids": taken])
        DiagLog.write("sync: took in \(taken.count) note(s) added by AI apps (acked \(r?.acked ?? 0))")
    }

    private func set(_ v: Bool) {
        on = v
        UserDefaults.standard.set(v, forKey: "syncThoughts")
    }

    // MARK: Changes

    /// A thought was saved, or its answer arrived.
    func changed(_ t: Thought) {
        guard on, !DemoMode.active, t.status == .saved, !t.displayText.isEmpty else { return }
        Task { if await !upload(t) { pendingUp.insert(t.id.uuidString); save() } }
    }

    func deleted(_ id: UUID) {
        guard on, !DemoMode.active else { return }
        pendingUp.remove(id.uuidString)
        pendingDelete.insert(id.uuidString)
        save()
        kick()
    }

    /// Send what's waiting (app opened, network back). Bounded per run.
    func kick() {
        if on && aiNotes { Task { await refresh() } }
        guard on, !busy, !(pendingUp.isEmpty && pendingDelete.isEmpty) else { return }
        busy = true
        Task {
            await retryPending()
            busy = false
        }
    }

    private func savedThoughts() -> [Thought] {
        guard let context else { DiagLog.write("sync: no data store"); return [] }
        let saved = Thought.Status.saved.rawValue
        var d = FetchDescriptor<Thought>(predicate: #Predicate { $0.statusRaw == saved },
                                         sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
        d.fetchLimit = Self.maxUpload
        do {
            return try context.fetch(d).filter { !$0.displayText.isEmpty }
        } catch {
            DiagLog.write("sync: couldn't read thoughts: \(error.localizedDescription)")
            return []
        }
    }

    /// Upload every saved thought again (the button in AI apps, and when sync is turned on).
    func syncAll() async { guard on, !busy else { return }; await uploadAll() }

    private func uploadAll() async {
        let all = savedThoughts()
        DiagLog.write("sync: uploading \(all.count) saved thoughts")
        progress = "Found \(all.count) saved thoughts"
        busy = true
        defer { busy = false }
        var done = 0
        for t in all {
            guard on else { return }
            if await upload(t) {
                done += 1
                progress = "Uploaded \(done) of \(all.count)"
            } else {
                pendingUp.insert(t.id.uuidString); save()
                if lastError == "Waiting for a connection to sync." { break }
            }
        }
        progress = "\(done) of \(all.count) thoughts synced"
        DiagLog.write("sync: \(done) of \(all.count) uploaded")
    }

    private func retryPending() async {
        guard let backend else { return }
        for id in Array(pendingDelete.prefix(100)) {
            guard let req = try? backend.request("DELETE", "/v0/thoughts/\(id)") else { break }
            if let (data, resp) = try? await URLSession.shared.data(for: req), (try? backend.check(resp, data)) != nil {
                pendingDelete.remove(id); save()
            } else { break }   // offline: try again later
        }
        guard !pendingUp.isEmpty else { return }
        let byID = Dictionary(savedThoughts().map { ($0.id.uuidString, $0) }, uniquingKeysWith: { a, _ in a })
        for id in Array(pendingUp.prefix(100)) {
            guard let t = byID[id] else { pendingUp.remove(id); save(); continue }
            if await upload(t) { pendingUp.remove(id); save() }
            else if lastError == "Waiting for a connection to sync." { break }
        }
    }

    /// One thought to the server. True when stored (or never storable: don't retry forever).
    private func upload(_ t: Thought) async -> Bool {
        guard let backend else { return false }
        let id = t.id.uuidString
        do {
            struct R: Decodable { let ok: Bool }
            let _: R = try await backend.json("PUT", "/v0/thoughts/\(id)", body: body(t))
            if lastError == "Waiting for a connection to sync." { lastError = nil }
            return true
        } catch let e as APIError where e.status == 409 {
            set(false); pendingUp = []; save()      // turned off elsewhere
            lastError = "Sync was turned off."
            DiagLog.write("sync: server says sync is off")
            return true
        } catch let e as APIError where e.status == 422 || e.status == 413 {
            lastError = e.status == 413 ? "Too many thoughts on the server." : "A thought couldn't be synced."
            DiagLog.write("sync: refused HTTP \(e.status): \(e.body.prefix(200))")
            return true
        } catch let e as APIError {
            lastError = "Server error \(e.status) while syncing."
            DiagLog.write("sync: HTTP \(e.status): \(e.body.prefix(200))")
            return false
        } catch {
            lastError = "Waiting for a connection to sync."
            DiagLog.write("sync: \(error.localizedDescription)")
            return false
        }
    }

    private func body(_ t: Thought) -> [String: Any] {
        let dest = ["note": "note", "claude": "claude", "claudeCode": "claude_code", "mac": "mac", "notion": "notion", "reminder": "reminder"]
        var b: [String: Any] = [
            "created_at": ISO8601DateFormatter().string(from: t.createdAt),
            "source": String(t.source.prefix(32)), "duration_s": min(max(t.durationSeconds, 0), 3600),
            "destination": dest[t.destination.rawValue] ?? "note",
            "text": String(t.displayText.prefix(20000)), "original": String(t.originalTranscript.prefix(20000))]
        if let c = t.cleanedText { b["cleaned"] = String(c.prefix(20000)) }
        if let r = t.result { b["result"] = String(r.prefix(40000)) }
        return b
    }

    private func save() {
        UserDefaults.standard.set(Array(pendingUp), forKey: "syncPendingUp")
        UserDefaults.standard.set(Array(pendingDelete), forKey: "syncPendingDelete")
    }

    private func message(_ e: Error) -> String {
        if let e = e as? APIError, e.status == 403 { return "Sign in with your email first (Setup → Account)." }
        return "Couldn't reach the server. Try again."
    }
}

/// AI apps that can read synced thoughts over MCP, and approving new ones (ADR 0020).
extension BackendClient {
    struct MCPApproval: Decodable { let approval_id, client_name, redirect_host: String; let sync_on: Bool }
    struct MCPApp: Decodable, Identifiable { let client_id, name, connected: String; var id: String { client_id } }

    func mcpLookup(_ code: String) async throws -> MCPApproval {
        try await json("POST", "/v0/mcp/lookup", body: ["code": code])
    }

    func mcpDecide(_ approvalID: String, allow: Bool) async throws {
        struct R: Decodable { let ok: Bool }
        let _: R = try await json("POST", "/v0/mcp/decide", body: ["approval_id": approvalID, "allow": allow])
    }

    func mcpApps() async throws -> [MCPApp] {
        struct R: Decodable { let apps: [MCPApp] }
        let req = try request("GET", "/v0/mcp/apps")
        let (data, resp) = try await URLSession.shared.data(for: req)
        try check(resp, data)
        return try JSONDecoder().decode(R.self, from: data).apps
    }

    func mcpRemove(_ clientID: String) async throws {
        let req = try request("DELETE", "/v0/mcp/apps/\(clientID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? clientID)")
        let (data, resp) = try await URLSession.shared.data(for: req)
        try check(resp, data)
    }
}
