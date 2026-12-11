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
                Section("Watch") {
                    Text(c.watchStatus)
                    Button("Select watch in Garmin Connect") { c.selectWatch() }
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
            .navigationTitle("AgentFlow Probe")
        }
    }
}
