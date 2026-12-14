// Voice routing (docs/adr/0021-voice-routing.md): a destination spoken at the start, such as
// "Notion, …", "Ask Claude Code to …" or "Send this to my Mac …", picks where the thought goes.
// Only a clear command at the very start counts: the name must be followed by a pause
// (comma, colon, period…) or come after ask/tell/send/save. The watch's Review screen shows
// the choice before anything is sent. The original transcript is never changed.
// "Remind me …" (ADR 0026) is a reminder: ReminderParse finds the title and the time.
import Foundation

enum VoiceRoute {
    struct Match: Equatable {
        let destination: Thought.Destination
        let text: String          // what follows the command
        let command: String       // the words that were recognised, as spoken
        var due: Date? = nil      // reminders only: when, if a time was said
    }

    /// The name the watch uses for each destination (Session.ask).
    static func watchName(_ d: Thought.Destination) -> String {
        switch d {
        case .claude: return "Claude"
        case .claudeCode: return "Claude Code"
        case .mac: return "Type on Mac"
        case .notion: return "Notion"
        case .reminder: return "Reminder"
        case .note: return ""
        }
    }

    private static let names = #"(claude code|cloud code|clawed code|claude|notion|type (?:it )?on (?:my |the )?mac|my mac|mac)"#
    private static let patterns: [NSRegularExpression] = [
        // "Ask Claude Code to fix the tests", "Tell Claude: …"
        #"^(?:please\s+)?(?:ask|tell)\s+(claude code|cloud code|clawed code|claude)\b\s*[,:;.!—–-]*\s*(?:to\s+)?(.+)$"#,
        // "Send this to Notion: …", "Save to Notion …", "Add it to my Mac …"
        #"^(?:please\s+)?(?:send|save|add|put|type)\s+(?:this\s+|it\s+|that\s+)?(?:to|in|into|on)\s+"# + names + #"\b\s*[,:;.!—–-]*\s*(.+)$"#,
        // "Notion, buy oat milk", "Hey Claude: what's …", "Type on my Mac — dear Sam …"
        #"^(?:(?:hey|ok|okay)[,\s]+)?"# + names + #"\s*[,:;.!?—–-]+\s*(.+)$"#,
    ].map { try! NSRegularExpression(pattern: $0, options: [.caseInsensitive, .dotMatchesLineSeparators]) }

    static func parse(_ raw: String) -> Match? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let ns = s as NSString
        for re in patterns {
            guard let m = re.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)),
                  m.numberOfRanges == 3 else { continue }
            let name = ns.substring(with: m.range(at: 1)).lowercased()
            var rest = ns.substring(with: m.range(at: 2)).trimmingCharacters(in: .whitespacesAndNewlines)
            guard rest.rangeOfCharacter(from: .letters) != nil, let d = destination(name) else { continue }
            rest = rest.prefix(1).uppercased() + rest.dropFirst()
            let command = ns.substring(to: m.range(at: 2).location).trimmingCharacters(in: .whitespacesAndNewlines)
            return Match(destination: d, text: rest, command: command)
        }
        if let r = ReminderParse.parse(s) {
            return Match(destination: .reminder, text: r.title, command: "Remind me", due: r.due)
        }
        return nil
    }

    /// ADR 0027: "Claude Code in sandbox, run the tests" → ("sandbox", "Run the tests"). `names` are
    /// the folders Claude Code may use on the user's Mac (GET /v0/tasks/projects). Spaces, dashes
    /// and dots inside a name may be spoken or not ("web app" = "web-app"). Only at the start.
    static func project(in text: String, names: [String]) -> (project: String, text: String)? {
        let s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let ns = s as NSString
        for name in names.sorted(by: { $0.count > $1.count }) {      // "web-app-2" before "web-app"
            let chars = name.lowercased().filter { $0.isLetter || $0.isNumber }
            guard !chars.isEmpty else { continue }
            let spoken = chars.map { NSRegularExpression.escapedPattern(for: String($0)) }.joined(separator: #"[\s_.\-]?"#)
            let p = #"^(?:in|on|for|inside)\s+(?:the\s+|my\s+)?(?:folder\s+|project\s+)?"# + spoken
                + #"(?:\s+(?:folder|project))?\b[\s,:;.!—–-]*(?:to\s+)?(.+)$"#
            guard let re = try? NSRegularExpression(pattern: p, options: [.caseInsensitive, .dotMatchesLineSeparators]),
                  let m = re.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) else { continue }
            var rest = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
            guard rest.rangeOfCharacter(from: .letters) != nil else { continue }
            rest = rest.prefix(1).uppercased() + rest.dropFirst()
            return (name, rest)
        }
        return nil
    }

    private static func destination(_ name: String) -> Thought.Destination? {
        if name.hasSuffix("code") { return .claudeCode }
        if name == "claude" { return .claude }
        if name == "notion" { return .notion }
        if name.hasSuffix("mac") { return .mac }
        return nil
    }
}
