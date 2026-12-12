// Personal word list (Phase 2, ADR 0011): names and terms sent with each recording as
// spelling hints for transcription and cleanup. Kept on this phone; the server erases its
// copy with the transcript.
import SwiftUI

enum WordList {
    static let maxWords = 50
    static let maxLength = 40
    private static let key = "wordList"

    static var current: [String] {
        get { UserDefaults.standard.stringArray(forKey: key) ?? [] }
        set { UserDefaults.standard.set(normalize(newValue), forKey: key) }
    }

    static func normalize(_ words: [String]) -> [String] {
        var seen = Set<String>()
        return words
            .map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
            .filter { !$0.isEmpty && $0.count <= maxLength && seen.insert($0.lowercased()).inserted }
            .prefix(maxWords).map { $0 }
    }
}

struct WordListView: View {
    @State private var text = WordList.current.joined(separator: "\n")
    @State private var saved = false

    var body: some View {
        Form {
            Section {
                TextEditor(text: $text)
                    .frame(minHeight: 220)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } header: {
                Text("One per line")
            } footer: {
                Text("For example AgentFlow, Garmin, or people's names. Up to \(WordList.maxWords) entries of \(WordList.maxLength) characters.")
            }
            Section {
                Button("Save") {
                    WordList.current = text.split(whereSeparator: \.isNewline).map(String.init)
                    text = WordList.current.joined(separator: "\n")
                    saved = true
                }
                if saved { Label("Saved", systemImage: "checkmark").foregroundStyle(.green) }
            }
        }
        .navigationTitle("Word list")
    }
}
