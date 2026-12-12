// Connect Notion (docs/adr/0019-notion.md). The server only does the OAuth code exchange, which
// needs the client secret. The tokens then live in this iPhone's Keychain, and the phone creates
// the pages itself, so the AgentFlow server never sees what goes to Notion. Bounded retries.
import Foundation

@MainActor
final class Notion: ObservableObject {
    static let shared = Notion()
    static let api = URL(string: "https://api.notion.com/v1")!
    static let version = "2026-12-01"

    struct Page: Identifiable, Hashable { let id: String; let title: String }

    enum Outcome { case saved(String?), queued, failed(String) }

    struct Delivery: Codable {
        var id: String           // the Thought's id: one page per thought
        var body: Data
        var attempts = 0
        var nextAt = Date()
        var createdAt = Date()
    }

    static let maxQueued = 100
    static let maxAttempts = 8
    static let keepFor: TimeInterval = 3 * 86400
    static let backoff: [TimeInterval] = [30, 120, 600, 1800, 7200, 21600, 43200]

    var backend: BackendClient?

    @Published private(set) var connected = Keychain.read("notionAccess") != nil
    @Published private(set) var workspace = UserDefaults.standard.string(forKey: "notionWorkspace")
    @Published private(set) var page: Page? = Notion.loadPage()
    @Published var lastResult = UserDefaults.standard.string(forKey: "notionLast")
    @Published private(set) var pending = 0

    var alsoNotes: Bool {
        get { UserDefaults.standard.bool(forKey: "notionAlsoNotes") }
        set { UserDefaults.standard.set(newValue, forKey: "notionAlsoNotes"); objectWillChange.send() }
    }

    /// ADR 0022: when Claude or Claude Code answers, save the question and answer as a page.
    var alsoAnswers: Bool {
        get { UserDefaults.standard.bool(forKey: "notionAlsoAnswers") }
        set { UserDefaults.standard.set(newValue, forKey: "notionAlsoAnswers"); objectWillChange.send() }
    }

    private var queue: [Delivery] = []
    private var outcomes: [String: Outcome] = [:]
    private var sending = false
    private var timer: Timer?
    private let session: URLSession
    private let file: URL

    private init() {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 20
        cfg.httpCookieStorage = nil
        session = URLSession(configuration: cfg)
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        var f = base.appendingPathComponent("notion-queue.json")
        var v = URLResourceValues()
        v.isExcludedFromBackup = true
        try? f.setResourceValues(v)
        file = f
        if let d = try? Data(contentsOf: file), let q = try? JSONDecoder().decode([Delivery].self, from: d) { queue = q }
        pending = queue.count
    }

    var ready: Bool { connected && page != nil }

    // MARK: Connect

    struct Tokens: Decodable {
        let access_token: String
        let refresh_token: String?
        let workspace_name: String?
    }

    /// Step 1: the server makes the Notion sign-in address (state bound to this phone).
    func authorizeURL() async throws -> URL {
        guard let backend else { throw Failure("Sign in to AgentFlow first.") }
        struct R: Decodable { let authorize_url: String }
        do {
            let r: R = try await backend.json("POST", "/v0/integrations/notion/start", body: [:])
            guard let u = URL(string: r.authorize_url), u.host == "api.notion.com" else { throw Failure("Unexpected sign-in address.") }
            return u
        } catch let e as APIError where e.status == 503 {
            throw Failure("Notion isn't set up on the AgentFlow server yet.")
        }
    }

    /// Step 2: Notion sent the browser back to agentflow://notion?handoff=... (or ?error=...).
    func finish(_ callback: URL) async throws {
        guard let backend else { throw Failure("Sign in to AgentFlow first.") }
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        if let err = items.first(where: { $0.name == "error" })?.value {
            throw Failure(err == "declined" ? "Notion access wasn't allowed." : err == "expired"
                          ? "That took too long. Try again." : "Notion didn't connect. Try again.")
        }
        guard let h = items.first(where: { $0.name == "handoff" })?.value else { throw Failure("Notion didn't connect. Try again.") }
        let t: Tokens = try await backend.json("POST", "/v0/integrations/notion/claim", body: ["handoff": h])
        store(t)
        record("Connected to \(t.workspace_name ?? "Notion")")
    }

    func disconnect() {
        Keychain.delete("notionAccess")
        Keychain.delete("notionRefresh")
        for k in ["notionWorkspace", "notionPage"] { UserDefaults.standard.removeObject(forKey: k) }
        connected = false; workspace = nil; page = nil
        queue = []; persist()
        record(nil)
    }

    private func store(_ t: Tokens) {
        Keychain.write("notionAccess", t.access_token)
        if let r = t.refresh_token { Keychain.write("notionRefresh", r) }
        if let w = t.workspace_name { UserDefaults.standard.set(w, forKey: "notionWorkspace"); workspace = w }
        connected = true
    }

    // MARK: Pages

    /// Pages the user shared with AgentFlow when connecting (Notion's page picker).
    func pages() async throws -> [Page] {
        var req = try apiRequest("POST", "search")
        req.httpBody = try JSONSerialization.data(withJSONObject: [
            "filter": ["property": "object", "value": "page"], "page_size": 50])
        let (data, code, _) = try await send(req, allowRefresh: true)
        guard code == 200 else { throw Failure(code == 401 ? "Notion disconnected. Connect again." : "Notion error \(code).") }
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = obj["results"] as? [[String: Any]] else { return [] }
        return results.compactMap { r in
            guard let id = r["id"] as? String else { return nil }
            let props = r["properties"] as? [String: Any] ?? [:]
            let title = props.values.compactMap { $0 as? [String: Any] }
                .first { ($0["type"] as? String) == "title" }
                .flatMap { $0["title"] as? [[String: Any]] }?
                .compactMap { $0["plain_text"] as? String }.joined() ?? ""
            return Page(id: id, title: title.isEmpty ? "Untitled" : title)
        }
    }

    func choose(_ p: Page) {
        UserDefaults.standard.set([p.id, p.title], forKey: "notionPage")
        page = p
    }

    private static func loadPage() -> Page? {
        guard let a = UserDefaults.standard.stringArray(forKey: "notionPage"), a.count == 2 else { return nil }
        return Page(id: a[0], title: a[1])
    }

    // MARK: Saving

    /// Make a page for this thought under the chosen page. Tries once right away; if Notion
    /// can't be reached it stays queued on the phone and is retried (bounded).
    func save(_ t: Thought) async -> Outcome {
        if DemoMode.active { return .failed("Demo mode: nothing is sent.") }
        guard connected else { return .failed("Notion isn't connected. Connect it in the phone's Setup.") }
        guard let page else { return .failed("Pick a Notion page in the phone's Setup.") }
        guard !t.displayText.isEmpty else { return .failed("Nothing to save.") }
        guard let body = try? JSONSerialization.data(withJSONObject: Self.pageBody(t, parent: page.id)) else {
            return .failed("Couldn't prepare the page.")
        }
        let id = t.id.uuidString
        queue.removeAll { $0.id == id }
        queue.append(Delivery(id: id, body: body))
        if queue.count > Self.maxQueued { queue.removeFirst(queue.count - Self.maxQueued) }
        outcomes[id] = nil
        persist()
        if sending { return .queued }
        await runDrain()
        return outcomes.removeValue(forKey: id) ?? .queued
    }

    /// Notion page: title from the first words; the text as said (cleaned if cleanup ran),
    /// and the original transcript kept separately when cleanup changed it (CLAUDE.md).
    static func pageBody(_ t: Thought, parent: String) -> [String: Any] {
        let text = t.displayText
        let firstLine = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? text
        let title = firstLine.count > 80 ? String(firstLine.prefix(79)) + "…" : firstLine
        var blocks: [[String: Any]] = paragraphs(text)
        if let answer = t.result, !answer.isEmpty, t.destination == .claude || t.destination == .claudeCode {
            blocks.append(["object": "block", "type": "heading_3",
                           "heading_3": ["rich_text": [rich(t.destination == .claude ? "Claude's answer" : "Claude Code's report")]]])
            blocks += paragraphs(answer)
        }
        if let cleaned = t.cleanedText, !cleaned.isEmpty, cleaned != t.originalTranscript, !t.originalTranscript.isEmpty {
            blocks.append(["object": "block", "type": "divider", "divider": [String: Any]()])
            blocks.append(["object": "block", "type": "heading_3",
                           "heading_3": ["rich_text": [rich("Original (as transcribed)")]]])
            blocks += paragraphs(t.originalTranscript)
        }
        let when = t.createdAt.formatted(date: .abbreviated, time: .shortened)
        var footer = rich("AgentFlow · \(when) · \(t.source)")
        footer["annotations"] = ["color": "gray"]
        blocks.append(["object": "block", "type": "paragraph", "paragraph": ["rich_text": [footer]]])
        return ["parent": ["page_id": parent],
                "properties": ["title": ["title": [rich(title)]]],
                "children": Array(blocks.prefix(100))]
    }

    private static func rich(_ s: String) -> [String: Any] { ["type": "text", "text": ["content": s]] }

    /// Notion allows 2000 characters per text item: split long text into paragraphs.
    private static func paragraphs(_ s: String) -> [[String: Any]] {
        var out: [[String: Any]] = []
        var rest = Substring(s)
        while !rest.isEmpty && out.count < 40 {
            let piece = rest.prefix(1900)
            rest = rest.dropFirst(piece.count)
            out.append(["object": "block", "type": "paragraph", "paragraph": ["rich_text": [rich(String(piece))]]])
        }
        return out
    }

    /// Send whatever is due. Safe to call any time (app opened, network back, timer).
    func kick() {
        guard !sending, !queue.isEmpty else { return }
        Task { await runDrain() }
    }

    private func runDrain() async {
        guard !sending else { return }
        sending = true
        await drain()
        sending = false
        scheduleNext()
    }

    private func drain() async {
        queue.removeAll { Date().timeIntervalSince($0.createdAt) > Self.keepFor }
        while let i = queue.firstIndex(where: { $0.nextAt <= Date() }) {
            guard connected else { queue = []; break }
            var d = queue[i]
            d.attempts += 1
            let result = await post(d)
            guard let j = queue.firstIndex(where: { $0.id == d.id }) else { continue }
            switch result {
            case .saved(let url):
                queue.remove(at: j)
                outcomes[d.id] = .saved(url)
                record("Saved a page")
            case .retry(let why, let after) where d.attempts < Self.maxAttempts:
                d.nextAt = Date().addingTimeInterval(after ?? Self.backoff[min(d.attempts - 1, Self.backoff.count - 1)])
                queue[j] = d
                outcomes[d.id] = .queued
                record("Will retry: \(why)")
            case .retry(let why, _), .giveUp(let why):
                queue.remove(at: j)
                outcomes[d.id] = .failed(why)
                record("Not saved: \(why)")
            }
            persist()
        }
        persist()
    }

    private enum Result { case saved(String?), retry(String, TimeInterval?), giveUp(String) }

    private func post(_ d: Delivery) async -> Result {
        do {
            var req = try apiRequest("POST", "pages")
            req.httpBody = d.body
            let (data, code, retryAfter) = try await send(req, allowRefresh: true)
            switch code {
            case 200:
                let url = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["url"] as? String
                return .saved(url)
            case 401: return .giveUp("Notion disconnected. Connect it again in the phone's Setup.")
            case 403, 404: return .giveUp("AgentFlow can't add to that Notion page. Pick a page again in Setup.")
            case 409, 429, 500...599: return .retry("Notion busy (HTTP \(code))", retryAfter)
            default: return .giveUp("Notion refused the page (HTTP \(code)).")
            }
        } catch let f as Failure {
            return .giveUp(f.message)
        } catch {
            return .retry("no connection", nil)
        }
    }

    private func apiRequest(_ method: String, _ path: String) throws -> URLRequest {
        guard Keychain.read("notionAccess") != nil else { throw Failure("Notion isn't connected.") }
        var r = URLRequest(url: Self.api.appendingPathComponent(path))
        r.httpMethod = method
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue(Self.version, forHTTPHeaderField: "Notion-Version")
        return r
    }

    /// Adds the token; on 401 renews it once through the server, then tries again.
    private func send(_ base: URLRequest, allowRefresh: Bool) async throws -> (Data, Int, TimeInterval?) {
        var req = base
        req.setValue("Bearer \(Keychain.read("notionAccess") ?? "")", forHTTPHeaderField: "Authorization")
        let (data, resp) = try await session.data(for: req)
        let http = resp as? HTTPURLResponse
        let code = http?.statusCode ?? 0
        if code == 401, allowRefresh, await refresh() { return try await send(base, allowRefresh: false) }
        let after = http?.value(forHTTPHeaderField: "Retry-After").flatMap(TimeInterval.init).map { min(max($0, 1), 3600) }
        return (data, code, after)
    }

    private func refresh() async -> Bool {
        guard let backend, let r = Keychain.read("notionRefresh") else { return false }
        do {
            let t: Tokens = try await backend.json("POST", "/v0/integrations/notion/refresh", body: ["refresh_token": r])
            store(t)
            return true
        } catch {
            return false
        }
    }

    private func scheduleNext() {
        timer?.invalidate()
        guard let next = queue.map(\.nextAt).min() else { return }
        timer = Timer.scheduledTimer(withTimeInterval: max(next.timeIntervalSinceNow, 1), repeats: false) { _ in
            Task { @MainActor in Notion.shared.kick() }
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
        UserDefaults.standard.set(line, forKey: "notionLast")
    }

    struct Failure: Error { let message: String; init(_ m: String) { message = m } }
}
