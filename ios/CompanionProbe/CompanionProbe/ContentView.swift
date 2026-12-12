import SwiftUI

struct ContentView: View {
    @EnvironmentObject var c: Coordinator
    @State private var signingOut = false
    @ObservedObject private var sync = ThoughtSync.shared
    @ObservedObject private var notion = Notion.shared
    @ObservedObject private var hooks = Webhooks.shared

    var body: some View {
        NavigationStack {
            Form {
                Section("Account") {
                    if c.accountID == nil {
                        NavigationLink("Sign in with email") { SignInView() }
                    } else {
                        NavigationLink { DevicesView() } label: { Label("Devices", systemImage: "applewatch") }
                        NavigationLink { RiskyCommandsView() } label: {
                            Label("Risky commands", systemImage: "exclamationmark.shield")
                        }
                        NavigationLink { AlwaysAllowedView() } label: {
                            Label("Always-allowed commands", systemImage: "checkmark.shield")
                        }
                        Button("Sign out", role: .destructive) { signingOut = true }
                    }
                }
                .confirmationDialog("Sign out of AgentFlow?", isPresented: $signingOut, titleVisibility: .visible) {
                    Button("Sign out", role: .destructive) { c.unpair() }
                } message: {
                    Text("Your thoughts stay on this iPhone. Sign in again with your email.")
                }
                Section("Claude") {
                    NavigationLink {
                        ClaudeSetupView()
                    } label: {
                        LabeledContent("Use Claude through", value: c.claudeAccess == .apiKey ? "API key"
                                       : c.claudeAccess == .plan ? "Claude plan (Mac)" : "Not set")
                    }
                }
                Section {
                    NavigationLink {
                        WebhookView()
                    } label: {
                        LabeledContent("Webhook", value: hooks.url == nil ? "Off" : (hooks.enabled ? "On" : "Paused"))
                    }
                    NavigationLink {
                        NotionView()
                    } label: {
                        LabeledContent("Notion", value: notion.ready ? "On" : notion.connected ? "Pick a page" : "Off")
                    }
                    NavigationLink {
                        AIAppsView()
                    } label: {
                        LabeledContent("AI apps (MCP)", value: sync.on ? "Sync on" : "Sync off")
                    }
                } header: {
                    Text("Integrations")
                } footer: {
                    Text("Save to Notion, let Claude or ChatGPT search your thoughts, or send them to Slack, Zapier, n8n or your own server.")
                }
                Section {
                    NavigationLink {
                        WordListView()
                    } label: {
                        LabeledContent("Word list", value: WordList.current.isEmpty ? "Empty" : "\(WordList.current.count) words")
                    }
                } footer: {
                    Text("Names and terms you use, so they're spelled right when you speak.")
                }
                Section("Watch") {
                    Text(c.watchStatus)
                    Button("Select watch in Garmin Connect") { c.selectWatch() }
                }
                Section {
                    Toggle("Arm mic for the watch", isOn: Binding(get: { c.keepArmed }, set: { c.setArmed($0) }))
                    if c.keepArmed {
                        Label(c.armNote, systemImage: c.isArmed ? "mic.fill" : "mic.slash")
                            .foregroundStyle(c.isArmed ? .green : .orange)
                    }
                } header: {
                    Text("Watch button")
                } footer: {
                    Text(c.keepArmed
                         ? "The watch works with your phone locked. Only the moments between START and stop on the watch (plus half a second before) are recorded; nothing else is kept. A phone call pauses it until you open this app."
                         : "Off: keep this app open on screen while you use the watch. Turn on to arm the mic every time this app opens.")
                }
                Section("Push-to-talk") {
                    Button(c.isRecording ? "Stop" : "Record (phone test)") { c.toggleRecording() }
                        .foregroundStyle(c.isRecording ? .red : .accentColor)
                    if !c.lastTranscript.isEmpty { Text(c.lastTranscript) }
                }
                Section("Server (developer)") {
                    TextField("https://….ts.net", text: $c.serverURL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                Section("Log") {
                    ForEach(Array(c.log.reversed().enumerated()), id: \.offset) { _, line in
                        Text(line).font(.caption.monospaced())
                    }
                }
            }
            .navigationTitle("Setup")

        }
    }
}
