// Thoughts library (docs/adr/0004-one-app-thoughts-library.md): every capture is
// saved on the phone, whether or not it is sent anywhere.
import Foundation
import SwiftData

@Model
final class Thought {
    enum Status: String, Codable, CaseIterable {
        case waiting        // no signal: the clip is kept on the phone until it uploads
        case transcribing   // audio uploaded, waiting for text
        case saved          // transcript stored
        case failed         // upload or transcription failed (see errorMessage)

        var label: String {
            switch self {
            case .waiting: return "Waiting to send"
            case .transcribing: return "Transcribing"
            case .saved: return "Saved"
            case .failed: return "Failed"
            }
        }
    }

    /// Where the capture went. Phase 3 adds real sending; until then everything is a note.
    enum Destination: String, Codable, CaseIterable {
        case note, claude, claudeCode, mac   // mac: typed at the Mac's cursor (Phase 2)
        case notion                          // a page in the user's Notion (ADR 0019)
        case reminder                        // an iPhone reminder, from "Remind me …" (ADR 0026)

        var label: String {
            switch self {
            case .note: return "Note"
            case .claude: return "Claude"
            case .claudeCode: return "Claude Code"
            case .mac: return "Mac"
            case .notion: return "Notion"
            case .reminder: return "Reminder"
            }
        }
    }

    var id: UUID
    var createdAt: Date
    /// "iPhone mic" or "Watch mic" (ADR 0003).
    var source: String
    var durationSeconds: Double
    /// Exactly what speech-to-text returned. Never edited (CLAUDE.md).
    var originalTranscript: String
    /// Phase 2 cleanup result, kept separately from the original. Nil until then.
    var cleanedText: String?
    var destinationRaw: String
    var statusRaw: String
    /// Agent result, Phase 3+.
    var result: String?
    var errorMessage: String?
    var pinned: Bool
    /// The backend's recording id, for sync later.
    var serverRecordingID: String?
    /// Offline queue (UploadQueue): upload attempts so far and when to try next.
    var attempts: Int = 0
    var nextAttemptAt: Date? = nil
    /// Ask Claude (Phase 3, ADR 0008): the server task, its state and any problem.
    /// The answer itself goes in `result`.
    var taskID: String? = nil
    var askStateRaw: String? = nil      // asking | answered | failed | cancelled
    var askError: String? = nil
    var answerModel: String? = nil
    /// What the request cost on the user's own Claude account, when known (Claude Code).
    var costUSD: Double? = nil
    /// Voice routing (ADR 0021): a destination spoken at the start ("Notion, …"). The text after
    /// the command is what gets sent; the transcript itself is never changed.
    var routeRaw: String? = nil
    var routedText: String? = nil
    /// ADR 0026: when a spoken reminder is due, as shown on the watch's Review. Nil: no time.
    var reminderDue: Date? = nil
    /// ADR 0027: the Mac folder said for Claude Code ("Claude Code in sandbox, …"). Nil: the first.
    var project: String? = nil
    /// ADR 0022: a note an AI app added through the MCP server (its name), e.g. "Claude".
    var addedBy: String? = nil

    init(source: String, durationSeconds: Double) {
        id = UUID()
        createdAt = Date()
        self.source = source
        self.durationSeconds = durationSeconds
        originalTranscript = ""
        destinationRaw = Destination.note.rawValue
        statusRaw = Status.transcribing.rawValue
        pinned = false
    }

    var status: Status {
        get { Status(rawValue: statusRaw) ?? .failed }
        set { statusRaw = newValue.rawValue }
    }

    var destination: Destination {
        get { Destination(rawValue: destinationRaw) ?? .note }
        set { destinationRaw = newValue.rawValue }
    }

    /// The text to show: cleaned when it exists, else the original.
    var displayText: String {
        if let r = routedText, !r.isEmpty { return r }
        if let c = cleanedText, !c.isEmpty { return c }
        return originalTranscript
    }

    /// One thought as Markdown, for sharing or export.
    var markdown: String {
        var s = "## \(createdAt.formatted(date: .abbreviated, time: .shortened))\n\n\(originalTranscript)\n"
        if let c = cleanedText, !c.isEmpty, c != originalTranscript { s += "\n*Cleaned:* \(c)\n" }
        s += "\n*\(source) · \(destination.label) · \(status.label)*\n"
        if let r = result, !r.isEmpty { s += "\n**\(destination == .claude ? "Claude's answer" : "Result"):**\n\n\(r)\n" }
        return s
    }
}
