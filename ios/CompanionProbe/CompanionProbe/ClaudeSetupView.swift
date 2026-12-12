// Onboarding / Setup: choose how AgentFlow reaches Claude (ADR 0010).
import SwiftUI

struct ClaudeSetupView: View {
    @EnvironmentObject var c: Coordinator
    var onDone: (() -> Void)? = nil

    @State private var choice: ClaudeAccess = ClaudeAccess.current ?? .plan
    @State private var key = ""
    @State private var checking = false
    @State private var note: String?
    @State private var hasKey = APIKeyStore.hasKey

    var body: some View {
        Form {
            Section {
                Text("AgentFlow uses your own Claude account, so you pay Claude directly for what you use.")
                    .font(.callout)
            }
            Section {
                Picker("Use Claude through", selection: $choice) {
                    Text("Claude plan").tag(ClaudeAccess.plan)
                    Text("API key").tag(ClaudeAccess.apiKey)
                }
                .pickerStyle(.segmented)
            }
            if choice == .plan {
                Section {
                    Label("Uses your Claude Pro or Max plan through Claude Code on your Mac.", systemImage: "laptopcomputer")
                    Label("Your Mac needs to be on, with Claude Code signed in and AgentFlow running.", systemImage: "bolt.horizontal")
                    Button("Use my Claude plan") { save(.plan) }
                } footer: {
                    Text("Ask Claude and Claude Code both run on your Mac. Nothing is billed to AgentFlow.")
                }
            } else {
                Section {
                    Label("Questions go straight from this iPhone to Claude, billed to your API key.", systemImage: "key")
                    Label("No Mac needed for questions. Claude Code still runs on your Mac.", systemImage: "laptopcomputer")
                    if hasKey {
                        Label("A key is saved on this iPhone.", systemImage: "checkmark.seal")
                            .foregroundStyle(.green)
                    }
                    SecureField(hasKey ? "Replace key (sk-ant-…)" : "Paste your API key (sk-ant-…)", text: $key)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button(checking ? "Checking…" : "Check and save key") { Task { await checkAndSave() } }
                        .disabled(checking || key.trimmingCharacters(in: .whitespaces).count < 20)
                    if hasKey && key.isEmpty {
                        Button("Use the saved key") { save(.apiKey) }
                        Button("Remove key", role: .destructive) {
                            APIKeyStore.delete()
                            hasKey = false
                            if ClaudeAccess.current == .apiKey { c.setClaudeAccess(nil) }
                        }
                    }
                } footer: {
                    Text("Create a key at platform.claude.com. It's kept only in this iPhone's Keychain and sent only to Anthropic, never to the AgentFlow server.")
                }
            }
            if let note {
                Section { Text(note).foregroundStyle(.secondary) }
            }
        }
        .navigationTitle("Claude")
    }

    private func save(_ a: ClaudeAccess) {
        c.setClaudeAccess(a)
        note = a == .plan ? "Using your Claude plan through your Mac." : "Using your API key."
        onDone?()
    }

    private func checkAndSave() async {
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
        checking = true
        defer { checking = false }
        if let problem = await DirectClaude.check(key: k) {
            note = problem
            return
        }
        guard APIKeyStore.save(k) else {
            note = "Couldn't save the key on this iPhone."
            return
        }
        key = ""
        hasKey = true
        save(.apiKey)
    }
}

/// First run: ask once, before anything else.
struct ClaudeOnboardingView: View {
    var onDone: () -> Void

    var body: some View {
        NavigationStack {
            ClaudeSetupView(onDone: onDone)
                .navigationTitle("Connect Claude")
        }
        .interactiveDismissDisabled()
    }
}
