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
