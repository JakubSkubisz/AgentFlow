// Setup → Integrations (ADR 0018). Webhooks now; Notion and the MCP server come next.
import SwiftUI

struct WebhookView: View {
    @ObservedObject private var hooks = Webhooks.shared
    @State private var address = ""
    @State private var problem: String?
    @State private var showSecret = false
    @State private var confirmRemove = false

    var body: some View {
        Form {
            if let url = hooks.url {
                Section {
                    LabeledContent("Address", value: url).lineLimit(1).truncationMode(.middle)
                    Toggle("Send", isOn: Binding(get: { hooks.enabled }, set: { hooks.setEnabled($0) }))
                } footer: {
                    Text("Whoever runs this address receives everything you choose to send below. Treat it like a password.")
                }
                Section("What to send") {
                    ForEach(Webhooks.Kind.allCases) { k in
                        Toggle(k.label, isOn: Binding(get: { hooks.isOn(k) }, set: { hooks.set(k, $0) }))
                    }
                }
                Section {
                    Button("Send a test") { hooks.sendTest() }
                    if let last = hooks.lastResult { Text(last).font(.footnote).foregroundStyle(.secondary) }
                    if hooks.pending > 0 { Text("\(hooks.pending) waiting to send").font(.footnote).foregroundStyle(.orange) }
                }
                Section {
                    HStack {
                        Text(showSecret ? (hooks.secret ?? "") : "whsec_••••••••").font(.footnote.monospaced()).lineLimit(1)
                        Spacer()
                        Button(showSecret ? "Hide" : "Show") { showSecret.toggle() }.buttonStyle(.borderless)
                    }
                    Button("Copy secret") { UIPasteboard.general.string = hooks.secret }
                    Button("Make a new secret") { hooks.newSecret() }
                } header: {
                    Text("Signing secret")
                } footer: {
                    Text("Every delivery is signed (Standard Webhooks: webhook-id, webhook-timestamp, webhook-signature). Give this secret to the receiver so it can check deliveries really came from you.")
                }
                Section {
                    Button("Remove webhook", role: .destructive) { confirmRemove = true }
                }
            } else {
                Section {
                    TextField("https://…", text: $address)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button("Save") {
                        problem = Webhooks.validate(address)
                        if problem == nil { hooks.save(url: address) }
                    }
                    .disabled(address.isEmpty)
                    if let problem { Text(problem).foregroundStyle(.red).font(.footnote) }
                } header: {
                    Text("Webhook address")
                } footer: {
                    Text("Your iPhone sends each thought you save, and each answer from Claude or Claude Code, to this address. It works with Slack incoming webhooks, Zapier (Catch Hook), Make, n8n, or your own server. AgentFlow's server never sees these deliveries.")
                }
            }
        }
        .navigationTitle("Webhook")
        .confirmationDialog("Remove the webhook?", isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("Remove", role: .destructive) { hooks.remove() }
        } message: {
            Text("Nothing more is sent. Deliveries still waiting are dropped.")
        }
    }
}

// Setup → Integrations → Notion (ADR 0019).
import AuthenticationServices

struct NotionView: View {
    @ObservedObject private var notion = Notion.shared
    @Environment(\.webAuthenticationSession) private var webAuth
    @State private var busy = false
    @State private var problem: String?
    @State private var pages: [Notion.Page] = []
    @State private var loadingPages = false
    @State private var confirmDisconnect = false

    var body: some View {
        Form {
            if notion.connected {
                Section {
                    LabeledContent("Workspace", value: notion.workspace ?? "Notion")
                } footer: {
                    Text("Your iPhone creates the pages itself. AgentFlow's server never sees what you save.")
                }
                Section {
                    if loadingPages { ProgressView() }
                    ForEach(pages) { p in
                        Button {
                            notion.choose(p)
                        } label: {
                            HStack {
                                Text(p.title).foregroundStyle(.primary)
                                Spacer()
                                if notion.page?.id == p.id { Image(systemName: "checkmark") }
                            }
                        }
                    }
                    if !loadingPages && pages.isEmpty {
                        Text(notion.page.map { "Saving under “\($0.title)”." } ?? "No pages shared with AgentFlow yet.")
                            .foregroundStyle(.secondary)
                    }
                    Button("Reload pages") { Task { await loadPages() } }
                } header: {
                    Text("Save new pages under")
                } footer: {
                    Text("Only pages you shared with AgentFlow when connecting are listed. To add more, tap Connect again and pick them.")
                }
                Section {
                    Toggle("Also save notes to Notion", isOn: Binding(get: { notion.alsoNotes }, set: { notion.alsoNotes = $0 }))
                    Toggle("Also save answers to Notion", isOn: Binding(get: { notion.alsoAnswers }, set: { notion.alsoAnswers = $0 }))
                } footer: {
                    Text("On the watch, “Notion” in Send to always saves a page. With this on, thoughts you Save as notes go to Notion too.")
                }
                Section {
                    if let last = notion.lastResult { Text(last).font(.footnote).foregroundStyle(.secondary) }
                    if notion.pending > 0 { Text("\(notion.pending) waiting to send").font(.footnote).foregroundStyle(.orange) }
                    Button("Connect again (choose pages)") { Task { await connect() } }.disabled(busy)
                    Button("Disconnect Notion", role: .destructive) { confirmDisconnect = true }
                }
            } else {
                Section {
                    Button {
                        Task { await connect() }
                    } label: {
                        HStack { Text("Connect Notion"); if busy { Spacer(); ProgressView() } }
                    }
                    .disabled(busy)
                } footer: {
                    Text("You'll sign in to Notion and choose which pages AgentFlow may add to. AgentFlow can only add new pages; it can't change or delete yours.")
                }
            }
            if let problem { Section { Text(problem).foregroundStyle(.red) } }
        }
        .navigationTitle("Notion")
        .task { if notion.connected { await loadPages() } }
        .confirmationDialog("Disconnect Notion?", isPresented: $confirmDisconnect, titleVisibility: .visible) {
            Button("Disconnect", role: .destructive) { notion.disconnect(); pages = [] }
        } message: {
            Text("AgentFlow stops saving to Notion. Pages already saved stay in Notion.")
        }
    }

    private func connect() async {
        busy = true; problem = nil
        defer { busy = false }
        do {
            let url = try await notion.authorizeURL()
            let back = try await webAuth.authenticate(using: url, callbackURLScheme: "agentflow",
                                                      preferredBrowserSession: .ephemeral)
            try await notion.finish(back)
            await loadPages()
            if notion.page == nil, pages.count == 1 { notion.choose(pages[0]) }
        } catch let e as Notion.Failure {
            problem = e.message
        } catch let e as ASWebAuthenticationSessionError where e.code == .canceledLogin {
            // the user closed the sign-in sheet
        } catch {
            problem = "Couldn't connect: \(error.localizedDescription)"
        }
    }

    private func loadPages() async {
        loadingPages = true
        defer { loadingPages = false }
        do { pages = try await notion.pages() }
        catch let e as Notion.Failure { problem = e.message }
        catch { problem = "Couldn't load Notion pages. Check your connection." }
    }
}

// Setup → Integrations → AI apps (ADR 0020): Sync Thoughts, the MCP address, approving a
// connection with the code the AI app's sign-in page shows, and removing connected apps.
struct AIAppsView: View {
    @EnvironmentObject private var c: Coordinator
    @ObservedObject private var sync = ThoughtSync.shared
    @State private var confirmOff = false
    @State private var working = false
    @State private var code = ""
    @State private var pending: BackendClient.MCPApproval?
    @State private var apps: [BackendClient.MCPApp] = []
    @State private var problem: String?
    @State private var copied = false

    private var address: String { (c.backend.baseURL?.absoluteString ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/mcp" }

    var body: some View {
        Form {
            Section {
                Toggle("Sync Thoughts", isOn: Binding(get: { sync.on }, set: { want in
                    if want { Task { working = true; await sync.setOn(true); working = false } }
                    else { confirmOff = true }
                }))
                .disabled(working)
                if let p = sync.progress, sync.on { Text(p).font(.footnote).foregroundStyle(.secondary) }
                if sync.on {
                    Button("Sync all now") { Task { working = true; await sync.syncAll(); working = false } }.disabled(working)
                }
                if let e = sync.lastError { Text(e).font(.footnote).foregroundStyle(.orange) }
            } footer: {
                Text("Off by default. When on, your saved thoughts and agents' answers are copied to the AgentFlow server so AI apps you connect below can search them. Turning it off deletes every copy from the server. Thoughts stay on this phone either way.")
            }

            if sync.on {
                Section {
                    Toggle("Let AI apps add notes", isOn: Binding(get: { sync.aiNotes }, set: { want in
                        Task { working = true; await sync.setAINotes(want); working = false }
                    }))
                    .disabled(working)
                } footer: {
                    Text("Off by default. When on, an app you connected can save a note here when you ask it to (\"remember this\"). Notes show in Thoughts marked with the app's name. Up to 50 a day; apps still can't change or delete anything.")
                }
            }

            Section {
                Text(address).font(.footnote.monospaced()).textSelection(.enabled)
                Button(copied ? "Copied" : "Copy address") { UIPasteboard.general.string = address; copied = true }
            } header: {
                Text("MCP server address")
            } footer: {
                Text("Claude: Settings → Connectors → Add custom connector, paste this address. Claude Code: claude mcp add --transport http agentflow <address>. ChatGPT: Settings → Connectors (Business and Enterprise plans). The app then shows a 6-digit code: enter it below.")
            }

            Section("Approve a connection") {
                if let p = pending {
                    Text("**\(p.client_name)** (\(p.redirect_host)) wants to read the thoughts you sync to AgentFlow. It can't change or delete anything, and it can add notes only if you allow that above.")
                    if !p.sync_on { Text("Sync Thoughts is off, so it will find nothing until you turn it on.").font(.footnote).foregroundStyle(.orange) }
                    Button("Allow") { Task { await decide(true) } }.disabled(working)
                    Button("Don't allow", role: .destructive) { Task { await decide(false) } }.disabled(working)
                } else {
                    TextField("6-digit code", text: $code).keyboardType(.numberPad)
                        .onChange(of: code) { _, v in code = String(v.filter(\.isNumber).prefix(6)) }
                    Button("Continue") { Task { await lookup() } }.disabled(code.count != 6 || working)
                }
            }

            Section {
                if apps.isEmpty { Text("None yet").foregroundStyle(.secondary) }
                ForEach(apps) { a in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(a.name)
                            Text("Connected \(String(a.connected.prefix(10)))").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Remove", role: .destructive) { Task { await remove(a) } }.buttonStyle(.borderless)
                    }
                }
            } header: {
                Text("Connected AI apps")
            } footer: {
                Text("Removing an app signs it out at once. It would need your approval again.")
            }
            if let problem { Section { Text(problem).foregroundStyle(.red) } }
        }
        .navigationTitle("AI apps")
        .task { await sync.refresh(); await loadApps() }
        .refreshable { await sync.refresh(); await loadApps() }
        .confirmationDialog("Turn off Sync Thoughts?", isPresented: $confirmOff, titleVisibility: .visible) {
            Button("Turn off and delete from server", role: .destructive) {
                Task { working = true; await sync.setOn(false); working = false }
            }
        } message: {
            Text("Every synced thought is deleted from the AgentFlow server. Connected AI apps will find nothing. Your thoughts stay on this phone.")
        }
    }

    private func lookup() async {
        working = true; problem = nil
        defer { working = false }
        do { pending = try await c.backend.mcpLookup(code) }
        catch let e as APIError where e.status == 404 { problem = "No sign-in is waiting with that code. Check it, or start again from the AI app." }
        catch let e as APIError where e.status == 429 { problem = "Too many tries. Wait a few minutes." }
        catch let e as APIError where e.status == 403 { problem = "Sign in with your email first (Setup → Account)." }
        catch { problem = "Couldn't reach the server." }
    }

    private func decide(_ allow: Bool) async {
        guard let p = pending else { return }
        working = true; problem = nil
        defer { working = false }
        do {
            try await c.backend.mcpDecide(p.approval_id, allow: allow)
            pending = nil; code = ""
            problem = nil
            if allow { try? await Task.sleep(for: .seconds(4)); await loadApps() }
        } catch { problem = "That request expired. Start again from the AI app." ; pending = nil }
    }

    private func loadApps() async { apps = (try? await c.backend.mcpApps()) ?? apps }

    private func remove(_ a: BackendClient.MCPApp) async {
        do { try await c.backend.mcpRemove(a.client_id); await loadApps() }
        catch { problem = "Couldn't remove it. Try again." }
    }
}
