// The Thoughts library screen (ADR 0004): list, search, filters, pin, delete,
// share and export as Markdown.
import SwiftData
import SwiftUI

struct ThoughtsView: View {
    @Environment(\.modelContext) private var context
    @EnvironmentObject private var c: Coordinator
    @Query(sort: \Thought.createdAt, order: .reverse) private var all: [Thought]
    @State private var search = DemoMode.search
    @State private var statusFilter: Thought.Status?
    @State private var destinationFilter: Thought.Destination?
    @State private var path: [Thought] = []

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
        NavigationStack(path: $path) {
            List {
                if c.waitingCount > 0 {
                    Section {
                        Label("\(c.waitingCount) waiting to send. They upload by themselves when your phone is back online.",
                              systemImage: "icloud.and.arrow.up")
                            .foregroundStyle(.orange)
                            .font(.subheadline)
                    }
                }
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
            .searchable(text: $search,
                        placement: DemoMode.search.isEmpty ? .automatic : .navigationBarDrawer(displayMode: .always),
                        prompt: "Search thoughts")
            .navigationTitle("Thoughts")
            .navigationDestination(for: Thought.self) { ThoughtDetailView(thought: $0) }
            .onAppear { if DemoMode.openNewest, path.isEmpty, let t = all.first { path = [t] } }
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
                Text(t.displayText.isEmpty ? (t.status == .waiting ? "Recording waiting to send…" : t.status == .failed ? "Not transcribed" : "Transcribing…") : t.displayText)
                    .lineLimit(3)
                    .foregroundStyle(t.status == .failed ? .secondary : .primary)
                HStack(spacing: 6) {
                    Text(t.createdAt.formatted(date: .abbreviated, time: .shortened))
                    if t.destination != .note { Text("· \(t.destination.label)") }
                    if let who = t.addedBy { Text("· Added by \(who)").foregroundStyle(.purple) }
                    if t.askStateRaw == "asking" { Text("· Asking…").foregroundStyle(.orange) }
                    if t.askStateRaw == "failed" { Text("· Not answered").foregroundStyle(.red) }
                    if t.status != .saved {
                        Text("· \(t.status.label)").foregroundStyle(t.status == .failed ? .red : .orange)
                        if t.status == .waiting, t.attempts > 0 { Text(t.attempts == 1 ? "(1 try)" : "(\(t.attempts) tries)") }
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
            Button(role: .destructive) { c.queue.forget(t); ThoughtSync.shared.deleted(t.id); context.delete(t); try? context.save() } label: { Label("Delete", systemImage: "trash") }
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
    @EnvironmentObject private var c: Coordinator
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            if let r = thought.routedText, !r.isEmpty {
                Section {
                    Text(r).textSelection(.enabled)
                } header: {
                    Text("Spoken destination: \(Thought.Destination(rawValue: thought.routeRaw ?? "")?.label ?? "…")")
                } footer: {
                    Text("You started by saying where it should go; this is the rest. The full transcript is below.")
                }
            }
            if let c = thought.cleanedText, !c.isEmpty {
                Section("Cleaned up") { Text(c).textSelection(.enabled) }
            }
            Section(thought.cleanedText?.isEmpty == false ? "Exactly as you said it" : "You said") {
                Text(thought.originalTranscript.isEmpty ? "—" : thought.originalTranscript)
                    .textSelection(.enabled)
            }
            if let r = thought.result, !r.isEmpty {
                Section(thought.destination == .claude ? "Claude's answer" : thought.destination == .claudeCode ? "Claude Code's report" : thought.destination == .mac ? "On your Mac" : "Result") {
                    Text((try? AttributedString(markdown: r, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(r))
                        .textSelection(.enabled)
                    if thought.answerModel == "mock" {
                        Text("Sample answer from the test server (mock).").font(.caption).foregroundStyle(.orange)
                    }
                }
            } else if thought.askStateRaw == "asking" {
                Section(thought.destination.label) { Label("Working…", systemImage: "ellipsis.bubble") }
            }
            if thought.destination == .reminder || thought.routeRaw == "reminder" {
                Section("Reminder") {
                    LabeledContent("When", value: thought.reminderDue?.formatted(date: .abbreviated, time: .shortened) ?? "No time")
                    if thought.askStateRaw == "failed" {
                        Button("Add to Reminders") { c.addReminder(thought) }
                    }
                }
            }
            if let e = thought.askError, thought.askStateRaw == "failed" {
                Section("Problem") { Text(e).foregroundStyle(.red) }
            }
            if let e = thought.errorMessage, !e.isEmpty, thought.status != .saved {
                Section(thought.status == .waiting ? "Last try" : "Problem") {
                    Text(e).foregroundStyle(thought.status == .waiting ? .orange : .red)
                    if thought.status == .waiting, let next = thought.nextAttemptAt {
                        Text("Next try \(next.formatted(date: .omitted, time: .shortened)), or as soon as the phone is back online.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if thought.status == .failed && c.queue.hasAudio(thought) {
                        Button("Retry now") { c.queue.retry(thought) }
                    }
                }
            }
            Section("Details") {
                LabeledContent("When", value: thought.createdAt.formatted(date: .complete, time: .shortened))
                LabeledContent("Source", value: thought.source)
                LabeledContent("Length", value: String(format: "%.1f s", thought.durationSeconds))
                LabeledContent("Destination", value: thought.destination.label)
                LabeledContent("Status", value: thought.status.label)
                if let m = thought.answerModel { LabeledContent("Answered by", value: m) }
                if let c = thought.costUSD { LabeledContent("Cost", value: String(format: "$%.3f", c)) }
                Toggle("Pinned", isOn: $thought.pinned)
            }
            Section {
                ShareLink(item: thought.markdown) { Label("Share", systemImage: "square.and.arrow.up") }
                Button(role: .destructive) {
                    c.queue.forget(thought)
                    ThoughtSync.shared.deleted(thought.id)
                    context.delete(thought)
                    try? context.save()
                    dismiss()
                } label: { Label("Delete from this phone", systemImage: "trash") }
            } footer: {
                Text(ThoughtSync.shared.on ? "Deleting removes it from this phone and from the synced copy on the server." : "Deleting removes it from this phone. The server already erased its copy of the text once this phone received it.")
            }
        }
        .navigationTitle("Thought")
        .navigationBarTitleDisplayMode(.inline)
    }
}
