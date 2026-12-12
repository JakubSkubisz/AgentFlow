import SwiftUI

struct ContentView: View {
    @EnvironmentObject var c: Coordinator

    var body: some View {
        NavigationStack {
            Form {
                Section("Server") {
                    TextField("https://….trycloudflare.com", text: $c.serverURL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    if let code = c.pairingCode {
                        Text("Pairing code: \(code)").font(.title2.monospacedDigit())
                    }
                    if c.isPaired {
                        Button("Unpair", role: .destructive) { c.unpair() }
                    } else {
                        Button("Pair with server") { c.pair() }
                            .disabled(c.pairingCode != nil || !c.serverURL.hasPrefix("https://"))
                    }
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
