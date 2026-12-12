// Phase 5 (ADR 0012): sign in with an emailed code, then manage devices, risky commands
// and always-allowed commands from Setup.
import SwiftUI
import UIKit

private func friendly(_ error: Error) -> String {
    guard let e = error as? APIError else { return "Couldn't reach the server. Check your connection." }
    switch (e.status, e.body) {
    case (401, let b) where b.contains("wrong_code"): return "That code isn't right. Check the email and try again."
    case (410, _): return "That code has expired. Send a new one."
    case (429, _): return "Too many tries. Wait a few minutes, then send a new code."
    case (422, let b) where b.contains("bad_email"): return "That doesn't look like an email address."
    case (404, let b) where b.contains("unknown_code"): return "No watch or Mac is showing that code. Check the number, or start pairing again."
    case (502, _): return "The email couldn't be sent. Try again in a minute."
    default: return "Something went wrong (\(e.status)). Try again."
    }
}

struct SignInView: View {
    @EnvironmentObject var c: Coordinator
    var onDone: () -> Void = {}
    @State private var email = ""
    @State private var code = ""
    @State private var codeSent = false
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                TextField("you@example.com", text: $email)
                    .keyboardType(.emailAddress).textContentType(.emailAddress)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .disabled(codeSent)
                if !codeSent {
                    Button(busy ? "Sending…" : "Email me a code") { send() }
                        .disabled(busy || !email.contains("@"))
                }
            } header: {
                Text("Your email")
            } footer: {
                if !codeSent {
                    Text("We'll email you a 6-digit code. No password. AgentFlow keeps only a scrambled fingerprint of your address, never the address itself.")
                }
            }
            if codeSent {
                Section {
                    TextField("6-digit code", text: $code)
                        .keyboardType(.numberPad).textContentType(.oneTimeCode)
                        .font(.title2.monospacedDigit())
                    Button(busy ? "Checking…" : "Sign in") { verify() }
                        .disabled(busy || code.count != 6)
                    Button("Use a different email or resend") { codeSent = false; code = "" }
                        .font(.footnote)
                } header: {
                    Text("Code")
                } footer: {
                    Text("Sent to \(email). It works for 10 minutes.")
                }
            }
            if let error {
                Section { Text(error).foregroundStyle(.red) }
            }
        }
        .navigationTitle("Sign in")
    }

    private func send() {
        busy = true; error = nil
        Task {
            do { try await c.backend.sendEmailCode(email.trimmingCharacters(in: .whitespaces)); codeSent = true }
            catch { self.error = friendly(error) }
            busy = false
        }
    }

    private func verify() {
        busy = true; error = nil
        Task {
            do {
                try await c.backend.verifyEmailCode(email.trimmingCharacters(in: .whitespaces), code: code,
                                                    label: UIDevice.current.name)
                c.signedIn()
                onDone()
            } catch { self.error = friendly(error) }
            busy = false
        }
    }
}

struct DevicesView: View {
    @EnvironmentObject var c: Coordinator
    @State private var info: BackendClient.AccountInfo?
    @State private var code = ""
    @State private var note: String?
    @State private var error: String?
    @State private var removing: BackendClient.AccountInfo.Device?

    var body: some View {
        Form {
            Section("Your devices") {
                if let info {
                    ForEach(info.devices) { d in
                        HStack {
                            Image(systemName: d.kind == "mac" ? "laptopcomputer" : d.kind == "phone" ? "iphone" : "applewatch")
                                .frame(width: 28)
                            VStack(alignment: .leading) {
                                Text(d.label)
                                Text(d.this_device ? "This iPhone" : d.kind == "mac" ? "Mac" : d.kind == "phone" ? "iPhone" : "Watch")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Remove", role: .destructive) { removing = d }
                                .buttonStyle(.borderless).font(.footnote)
                        }
                    }
                } else {
                    ProgressView()
                }
            }
            if let u = info?.transcription, u.limit_minutes > 0 {
                Section {
                    ProgressView(value: min(u.used_minutes, Double(u.limit_minutes)), total: Double(u.limit_minutes))
                    Text("\(u.used_minutes, specifier: "%.1f") of \(u.limit_minutes) minutes used in the last 24 hours")
                        .font(.footnote)
                } header: {
                    Text("Speech to text today")
                } footer: {
                    Text("Shared by all your devices. When it's used up, recordings stay on your phone and can be sent later.")
                }
            }
            Section {
                TextField("Code shown on the watch or Mac", text: $code)
                    .keyboardType(.numberPad).font(.body.monospacedDigit())
                Button("Add") { add() }.disabled(code.count != 6)
                if let note { Text(note).foregroundStyle(.green) }
            } header: {
                Text("Add a watch or Mac")
            } footer: {
                Text("Watch: open AgentFlow → Settings → Pair. Mac: run scripts/pair-mac.sh. Each shows a 6-digit code to type here.")
            }
            if let error { Section { Text(error).foregroundStyle(.red) } }
        }
        .navigationTitle("Devices")
        .task { await load() }
        .refreshable { await load() }
        .confirmationDialog(removing.map { "Remove \($0.label)?" } ?? "", isPresented: Binding(
            get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible) {
            Button("Remove", role: .destructive) { if let d = removing { remove(d) } }
        } message: {
            Text(removing?.this_device == true
                 ? "This signs this iPhone out. You can sign in again with your email."
                 : "It stops working with AgentFlow right away. You can add it again later with a new code.")
        }
    }

    private func load() async {
        do { info = try await c.backend.account(); error = nil } catch { self.error = friendly(error) }
    }

    private func add() {
        note = nil; error = nil
        Task {
            do {
                let kind = try await c.backend.confirmPairing(code: code)
                note = kind == "mac" ? "Mac added. It connects in a few seconds." : "Watch added. It connects in a few seconds."
                code = ""
                try? await Task.sleep(for: .seconds(4))
                await load()
            } catch { self.error = friendly(error) }
        }
    }

    private func remove(_ d: BackendClient.AccountInfo.Device) {
        Task {
            do {
                try await c.backend.removeDevice(d.id)
                if d.this_device { c.unpair() } else { await load() }
            } catch { self.error = friendly(error) }
        }
    }
}

struct RiskyCommandsView: View {
    @EnvironmentObject var c: Coordinator
    @State private var mode = "confirm"
    @State private var loaded = false
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                Picker("When Claude Code wants to run a risky command", selection: $mode) {
                    Text("Ask “Are you sure?” on the watch").tag("confirm")
                    Text("Never allow from the watch").tag("block")
                }
                .pickerStyle(.inline)
                .labelsHidden()
                .disabled(!loaded)
            } header: {
                Text("Risky commands")
            } footer: {
                Text("Risky means anything that deletes or moves files, overwrites a file, pushes or rewrites git history, uses sudo, or downloads and runs a script. With “Never allow”, Claude Code stops and tells you what it wanted to run, and you can do it yourself on the Mac.")
            }
            if let error { Section { Text(error).foregroundStyle(.red) } }
        }
        .navigationTitle("Risky commands")
        .task {
            if let info = try? await c.backend.account() { mode = info.risky_mode }
            loaded = true
        }
        .onChange(of: mode) { _, new in
            guard loaded else { return }
            Task {
                do { try await c.backend.setRiskyMode(new); error = nil } catch { self.error = friendly(error) }
            }
        }
    }
}

struct AlwaysAllowedView: View {
    @EnvironmentObject var c: Coordinator
    @State private var rules: [BackendClient.AccountInfo.Rule] = []
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                if rules.isEmpty {
                    Text("None yet").foregroundStyle(.secondary)
                }
                ForEach(rules) { r in
                    VStack(alignment: .leading) {
                        Text(r.rule.dropFirst(5).dropLast()).font(.body.monospaced())
                        Text("in \(r.project)").font(.caption).foregroundStyle(.secondary)
                    }
                    .swipeActions {
                        Button("Remove", role: .destructive) { remove(r) }
                    }
                }
            } footer: {
                Text("Commands you chose “Always” for on the watch. Claude Code runs them in that folder without asking. Only exact, safe commands can be added; risky ones always ask. Swipe left to remove.")
            }
            if let error { Section { Text(error).foregroundStyle(.red) } }
        }
        .navigationTitle("Always allowed")
        .task { await load() }
    }

    private func load() async {
        do { rules = try await c.backend.account().allow_rules } catch { self.error = friendly(error) }
    }

    private func remove(_ r: BackendClient.AccountInfo.Rule) {
        Task {
            do { try await c.backend.removeRule(r.id); await load() } catch { self.error = friendly(error) }
        }
    }
}
