// The Thoughts library screen (ADR 0004): list, search, filters, pin, delete,
// share and export as Markdown.
import SwiftData
import SwiftUI

struct ThoughtsView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Thought.createdAt, order: .reverse) private var all: [Thought]
    @State private var search = ""
    @State private var statusFilter: Thought.Status?
    @State private var destinationFilter: Thought.Destination?

    private var filtered: [Thought] {
        all.filter { t in
            (statusFilter == nil || t.status == statusFilter)
                && (destinationFilter == nil || t.destination == destinationFilter)
                && (search.isEmpty
                    || t.originalTranscript.localizedCaseInsensitiveContains(search)
                    || (t.cleanedText ?? "").localizedCaseInsensitiveContains(search))
        }
    }

    var body: some View {
        NavigationStack {
            List {
                let pinned = filtered.filter(\.pinned)
                let rest = filtered.filter { !$0.pinned }
                if !pinned.isEmpty {
                    Section("Pinned") { ForEach(pinned) { row($0) } }
                }
                Section(pinned.isEmpty ? "" : "All") { ForEach(rest) { row($0) } }
            }
            .overlay {
                if all.isEmpty {
                    ContentUnavailableView("No thoughts yet", systemImage: "waveform",
                                           description: Text("Press START on your watch and speak. Everything you say is saved here."))
                } else if filtered.isEmpty {
                    ContentUnavailableView.search(text: search)
                }
            }
            .searchable(text: $search, prompt: "Search thoughts")
            .navigationTitle("Thoughts")
            .navigationDestination(for: Thought.self) { ThoughtDetailView(thought: $0) }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { filterMenu }
                ToolbarItem(placement: .topBarTrailing) {
                    ShareLink(item: exportMarkdown(filtered)) { Image(systemName: "square.and.arrow.up") }
                        .disabled(filtered.isEmpty)
                }
            }
        }
    }

    private func row(_ t: Thought) -> some View {
        NavigationLink(value: t) {
            VStack(alignment: .leading, spacing: 4) {
                Text(t.status == .transcribing && t.displayText.isEmpty ? "Transcribing…" : t.displayText)
                    .lineLimit(3)
                    .foregroundStyle(t.status == .failed ? .secondary : .primary)
                HStack(spacing: 6) {
                    Text(t.createdAt.formatted(date: .abbreviated, time: .shortened))
                    if t.destination != .note { Text("· \(t.destination.label)") }
                    if t.status != .saved {
                        Text("· \(t.status.label)").foregroundStyle(t.status == .failed ? .red : .orange)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .swipeActions(edge: .leading) {
            Button { t.pinned.toggle() } label: {
                Label(t.pinned ? "Unpin" : "Pin", systemImage: t.pinned ? "pin.slash" : "pin")
            }
            .tint(.orange)
        }
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) { context.delete(t) } label: { Label("Delete", systemImage: "trash") }
        }
    }

    private var filterMenu: some View {
        Menu {
            Picker("Status", selection: $statusFilter) {
                Text("Any status").tag(Thought.Status?.none)
                ForEach(Thought.Status.allCases, id: \.self) { Text($0.label).tag(Thought.Status?.some($0)) }
            }
            Picker("Destination", selection: $destinationFilter) {
                Text("Any destination").tag(Thought.Destination?.none)
                ForEach(Thought.Destination.allCases, id: \.self) { Text($0.label).tag(Thought.Destination?.some($0)) }
            }
        } label: {
            Image(systemName: statusFilter == nil && destinationFilter == nil
                  ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
        }
    }
}

func exportMarkdown(_ thoughts: [Thought]) -> String {
    "# AgentFlow thoughts\n\n" + thoughts.map(\.markdown).joined(separator: "\n---\n\n")
}

struct ThoughtDetailView: View {
    @Bindable var thought: Thought
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            Section("You said") {
                Text(thought.originalTranscript.isEmpty ? "—" : thought.originalTranscript)
                    .textSelection(.enabled)
            }
            if let c = thought.cleanedText, !c.isEmpty {
                Section("Cleaned up") { Text(c).textSelection(.enabled) }
            }
            if let r = thought.result, !r.isEmpty {
                Section("Result") { Text(r).textSelection(.enabled) }
            }
            if let e = thought.errorMessage, !e.isEmpty {
                Section("Problem") { Text(e).foregroundStyle(.red) }
            }
            Section("Details") {
                LabeledContent("When", value: thought.createdAt.formatted(date: .complete, time: .shortened))
                LabeledContent("Source", value: thought.source)
                LabeledContent("Length", value: String(format: "%.1f s", thought.durationSeconds))
                LabeledContent("Destination", value: thought.destination.label)
                LabeledContent("Status", value: thought.status.label)
                Toggle("Pinned", isOn: $thought.pinned)
            }
            Section {
                ShareLink(item: thought.markdown) { Label("Share", systemImage: "square.and.arrow.up") }
                Button(role: .destructive) {
                    context.delete(thought)
                    dismiss()
                } label: { Label("Delete from this phone", systemImage: "trash") }
            } footer: {
                Text("Deleting removes it from this phone. The server's copy of the transcript is not touched yet; that comes with sync.")
            }
        }
        .navigationTitle("Thought")
        .navigationBarTitleDisplayMode(.inline)
    }
}
