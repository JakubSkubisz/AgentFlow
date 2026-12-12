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
