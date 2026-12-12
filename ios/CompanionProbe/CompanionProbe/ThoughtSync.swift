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
        struct R: Decodable { let on: Bool; let count: Int }
        guard let req = try? backend.request("GET", "/v0/sync"),
              let (data, resp) = try? await URLSession.shared.data(for: req),
              (try? backend.check(resp, data)) != nil,
              let r = try? JSONDecoder().decode(R.self, from: data) else { return }
        set(r.on)
        if r.on { progress = "\(r.count) thoughts on the server" }
    }

    private func set(_ v: Bool) {
        on = v
        UserDefaults.standard.set(v, forKey: "syncThoughts")
    }

    // MARK: Changes

    /// A thought was saved, or its answer arrived.
    func changed(_ t: Thought) {
        guard on, !DemoMode.active, t.status == .saved, !t.displayText.isEmpty else { return }
        pendingUp.insert(t.id.uuidString)
        save()
        kick()
    }

    func deleted(_ id: UUID) {
        guard on, !DemoMode.active else { return }
        pendingUp.remove(id.uuidString)
        pendingDelete.insert(id.uuidString)
        save()
        kick()
    }

    /// Send what's waiting (app opened, network back, after a change). Bounded per run.
    func kick() {
        guard on, !busy, !(pendingUp.isEmpty && pendingDelete.isEmpty) else { return }
        busy = true
        Task {
            await flush(limit: 100)
            busy = false
        }
    }

    private func uploadAll() async {
        guard let context else { return }
        let saved = Thought.Status.saved.rawValue
        var d = FetchDescriptor<Thought>(predicate: #Predicate { $0.statusRaw == saved },
                                         sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
        d.fetchLimit = Self.maxUpload
        let all = ((try? context.fetch(d)) ?? []).filter { !$0.displayText.isEmpty }
        for t in all { pendingUp.insert(t.id.uuidString) }
        save()
        busy = true
        await flush(limit: Self.maxUpload, total: all.count)
        busy = false
    }

    private func flush(limit: Int, total: Int? = nil) async {
        guard let backend else { return }
        var done = 0
        for id in pendingDelete.prefix(limit) {
            guard let req = try? backend.request("DELETE", "/v0/thoughts/\(id)") else { break }
            if let (data, resp) = try? await URLSession.shared.data(for: req), (try? backend.check(resp, data)) != nil {
                pendingDelete.remove(id); save()
            } else { break }   // offline: try again later
        }
        for id in Array(pendingUp.prefix(limit)) {
            guard let t = find(id) else { pendingUp.remove(id); continue }
            do {
                struct R: Decodable { let ok: Bool }
                let _: R = try await backend.json("PUT", "/v0/thoughts/\(id)", body: body(t))
                pendingUp.remove(id); save()
                done += 1
                if let total { progress = "Uploaded \(done) of \(total)" }
            } catch let e as APIError where e.status == 409 {
                set(false); pendingUp = []; save()      // turned off elsewhere
                lastError = "Sync was turned off."
                return
            } catch let e as APIError where e.status == 422 || e.status == 413 {
                pendingUp.remove(id); save()             // never going to fit: don't retry forever
                lastError = e.status == 413 ? "Too many thoughts on the server." : "A thought couldn't be synced."
            } catch {
                lastError = "Waiting for a connection to sync."
                break
            }
        }
        if total != nil { progress = "\(done) thoughts synced" }
        if pendingUp.isEmpty && pendingDelete.isEmpty && lastError == "Waiting for a connection to sync." { lastError = nil }
    }

    private func find(_ id: String) -> Thought? {
        guard let context, let uuid = UUID(uuidString: id) else { return nil }
        var d = FetchDescriptor<Thought>(predicate: #Predicate { $0.id == uuid })
        d.fetchLimit = 1
        return try? context.fetch(d).first
    }

    private func body(_ t: Thought) -> [String: Any] {
        let dest = ["note": "note", "claude": "claude", "claudeCode": "claude_code", "mac": "mac", "notion": "notion"]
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
