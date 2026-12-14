// Voice reminders (docs/adr/0026-voice-reminders.md): "Remind me to call Sam at 5" becomes the
// title "Call Sam", due today at 5 PM. A small, predictable reader for the ways people say times:
// Apple's NSDataDetector misses "at 5", "in 20 minutes" and "at 10 in the morning", and picks
// times already past (seen 2026-12-13), so it is only the fallback for written dates like
// "December 21". The watch's Review screen shows what was understood before anything is created,
// and the original transcript is never changed.
import Foundation

enum ReminderParse {
    struct Result: Equatable {
        let title: String
        let due: Date?
    }

    /// nil unless the text starts with "Remind me", "Set a reminder" or "Reminder,".
    static func parse(_ raw: String, now: Date = Date(), calendar cal: Calendar = .current) -> Result? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let t = trigger.firstMatch(in: text, range: whole(text)) else { return nil }
        var body = (text as NSString).substring(from: t.range.location + t.range.length)

        // What was said about when. Each phrase found is taken out of the title.
        var inMinutes: Int?
        if let g = take(relative, from: &body) {
            let n = g[0]!.lowercased(), hours = g[1]!.lowercased().hasPrefix("h")
            if n.hasPrefix("half") { inMinutes = hours ? 30 : nil }
            else if let v = Int(n) ?? number(n) { inMinutes = hours ? v * 60 : v }
        }
        var dayOffset: Int?, weekday: Int?, dayPart: String?
        if let g = take(day, from: &body) {
            if let w = g[0]?.lowercased() { dayOffset = 0; if w == "tonight" { dayPart = "night" } }
            else if g[1] != nil { dayOffset = 1 }
            else if let w = g[2]?.lowercased(), let i = weekdays.firstIndex(of: w) { weekday = i + 1 }
            if let p = g[3]?.lowercased() { dayPart = p }
        }
        var hour: Int?, minute = 0, meridiem: String?
        if let g = take(noonWords, from: &body) {
            hour = g[0]!.lowercased() == "midnight" ? 0 : 12; meridiem = "fixed"
        } else if let g = take(clock, from: &body), let h = Int(g[0]!) ?? number(g[0]!.lowercased()) {
            hour = h
            minute = g[1].flatMap { Int($0) } ?? g[2].flatMap { Int($0) ?? number($0.lowercased()) } ?? 0
            meridiem = ampm(g[3])
        } else if let g = take(bareAmPm, from: &body), let h = Int(g[0]!) {
            hour = h; minute = g[1].flatMap { Int($0) } ?? 0; meridiem = ampm(g[2])
        }
        if let g = take(part, from: &body) {
            if dayPart == nil { dayPart = (g[1] ?? (g[2] != nil ? "night" : nil))?.lowercased() }
            if g[0]?.lowercased() == "this" && dayOffset == nil && weekday == nil { dayOffset = 0 }
        }

        var due: Date?
        if let m = inMinutes {
            due = cal.date(byAdding: .minute, value: m, to: cal.dateInterval(of: .minute, for: now)?.start ?? now)
        } else if hour != nil || dayOffset != nil || weekday != nil || dayPart != nil {
            due = resolve(now: now, cal: cal, dayOffset: dayOffset, weekday: weekday, hour: hour,
                          minute: minute, meridiem: meridiem, dayPart: dayPart)
        } else if let (d, range) = writtenDate(body, now: now, cal: cal) {
            due = d
            body = (body as NSString).replacingCharacters(in: range, with: " ")
        }
        guard hour == nil || (0...23).contains(hour!), (0...59).contains(minute) else { return nil }
        let name = title(from: body)
        if name == "Reminder" && due == nil { return nil }      // just "Reminder": nothing to set
        return Result(title: name, due: due)
    }

    /// For the watch and the phone: "today 5:00 PM", "tomorrow 9:00 AM", "Fri 9:00 AM",
    /// "Mon, Dec 21, 9:00 AM", or "no time".
    static func describe(_ due: Date?, now: Date = Date(), calendar cal: Calendar = .current,
                         locale: Locale = .current) -> String {
        guard let due else { return "no time" }
        let p = parts(due, now: now, cal: cal, locale: locale, short: false)
        return p.far ? "\(p.day), \(p.time)" : "\(p.day) \(p.time)"
    }

    /// The watch's answer once it's set, with the time on its own line so it never splits
    /// ("Set for tomorrow" / "10:00 AM").
    static func answer(_ due: Date?, now: Date = Date(), calendar cal: Calendar = .current,
                       locale: Locale = .current) -> String {
        guard let due else { return "Added to Reminders\nno time" }
        let p = parts(due, now: now, cal: cal, locale: locale, short: true)
        return "Set for \(p.day)\n\(p.time)"
    }

    private static func parts(_ due: Date, now: Date, cal: Calendar, locale: Locale,
                              short: Bool) -> (day: String, time: String, far: Bool) {
        let f = DateFormatter()
        f.locale = locale
        f.timeZone = cal.timeZone
        f.setLocalizedDateFormatFromTemplate("jmm")
        let time = plain(f.string(from: due))
        let days = cal.dateComponents([.day], from: cal.startOfDay(for: now), to: cal.startOfDay(for: due)).day ?? 0
        switch days {
        case 0: return ("today", time, false)
        case 1: return ("tomorrow", time, false)
        case 2...6:
            f.setLocalizedDateFormatFromTemplate("EEE")
            return (plain(f.string(from: due)), time, false)
        default:
            f.setLocalizedDateFormatFromTemplate(short ? "MMMd" : "EEEMMMd")
            return (plain(f.string(from: due)), time, true)
        }
    }

    private static func plain(_ s: String) -> String {
        s.replacingOccurrences(of: "\u{202F}", with: " ").replacingOccurrences(of: "\u{00A0}", with: " ")
    }

    // MARK: when

    /// The first moment ahead that fits what was said.
    private static func resolve(now: Date, cal: Calendar, dayOffset: Int?, weekday: Int?, hour: Int?,
                                minute: Int, meridiem: String?, dayPart: String?) -> Date? {
        let today = cal.startOfDay(for: now)
        func plus(_ n: Int) -> Date { cal.date(byAdding: .day, value: n, to: today)! }
        var days: [Date]
        if dayOffset == 1 { days = [plus(1)] }
        else if let wd = weekday {
            let ahead = (wd - cal.component(.weekday, from: now) + 7) % 7
            days = ahead == 0 ? [today, plus(7)] : [plus(ahead)]       // "next Monday" = the coming one
        } else if dayOffset == 0 && hour == nil { days = [today] }     // "tonight": later today
        else { days = [today, plus(1)] }

        var hours: [Int]
        if var h = hour {
            if let m = meridiem {
                if m == "pm" && h < 12 { h += 12 }
                if m == "am" && h == 12 { h = 0 }
                hours = [h]
            } else if h >= 13 || h == 0 { hours = [h] }                 // "at 17:30"
            else if let p = dayPart { hours = [p == "morning" ? h % 12 : h % 12 + 12] }
            else if h == 12 { hours = [12] }
            else if h <= 6 { hours = [h + 12] }                         // nobody means 3 AM
            else { hours = [h, h + 12] }                                // 7–11: whichever comes next
        } else {
            hours = [["morning": 9, "afternoon": 14, "evening": 19, "night": 20][dayPart ?? ""] ?? 9]
        }
        for d in days {
            for h in hours {
                if let c = cal.date(bySettingHour: h, minute: hour == nil ? 0 : minute, second: 0, of: d), c > now { return c }
            }
        }
        // Said late ("tonight" at 11:40 PM): the next full hour.
        let next = cal.date(byAdding: .hour, value: 1, to: now)!
        return cal.date(bySettingHour: cal.component(.hour, from: next), minute: 0, second: 0, of: next)
    }

    /// Fallback for written dates ("on December 21"). A day with no time said gets 9 AM.
    private static func writtenDate(_ body: String, now: Date, cal: Calendar) -> (Date, NSRange)? {
        guard let det = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue),
              let m = det.firstMatch(in: body, range: whole(body)), var d = m.date else { return nil }
        let said = (body as NSString).substring(with: m.range)
        if saysTime.firstMatch(in: said, range: whole(said)) == nil {
            d = cal.date(bySettingHour: 9, minute: 0, second: 0, of: d) ?? d
        }
        return d > now ? (d, m.range) : nil
    }

    // MARK: title

    private static func title(from body: String) -> String {
        var s = body.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: #"^(?:[\s,:;.!?—–-]+|(?:to|that|about|for|on|at)\b)*"#, with: "",
                                   options: [.regularExpression, .caseInsensitive])
        s = s.replacingOccurrences(of: #"(?:\s+(?:on|at|by|to|for|and))?[\s,:;.!?—–-]*$"#, with: "",
                                   options: [.regularExpression, .caseInsensitive])
        s = s.trimmingCharacters(in: .whitespaces)
        guard !s.isEmpty else { return "Reminder" }
        return s.prefix(1).uppercased() + s.dropFirst()
    }

    // MARK: patterns

    private static let weekdays = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]
    private static let words: [String: Int] = [
        "a": 1, "an": 1, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7,
        "eight": 8, "nine": 9, "ten": 10, "eleven": 11, "twelve": 12, "fifteen": 15, "twenty": 20,
        "thirty": 30, "forty": 40, "forty five": 45, "fifty": 50, "sixty": 60, "ninety": 90]
    private static func number(_ w: String) -> Int? { words[w.replacingOccurrences(of: "-", with: " ")] }

    private static let trigger = rx(#"^(?:(?:hey|ok|okay|please|can you|could you|would you)[,\s]+)*(?:remind me|set (?:me )?a reminder|add a reminder|new reminder|reminder)\b[\s,:;.!—–-]*"#)
    private static let amount = #"(\d{1,3}|an?|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|fifteen|twenty|thirty|forty[- ]five|forty|fifty|sixty|ninety|half an?)"#
    private static let relative = rx(#"\b(?:in|after)\s+"# + amount + #"\s*(minutes?|mins?|hours?|hrs?)\b"#)
    private static let day = rx(#"\b(?:(today|tonight)|(tomorrow)|(?:on\s+|next\s+|this\s+)?(sunday|monday|tuesday|wednesday|thursday|friday|saturday))(?:\s+(morning|afternoon|evening|night))?\b"#)
    private static let noonWords = rx(#"\b(?:at\s+)?(noon|midday|midnight)\b"#)
    private static let clock = rx(#"\b(?:at|by|around)\s+(\d{1,2}|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve)(?:[:.](\d{2})|\s+(fifteen|thirty|forty[- ]five|\d{2})(?=\s|$|[,.;!?]))?\s*(a\.?m\.?|p\.?m\.?)?(?:\s*o'?clock)?(?!\w)"#)
    private static let bareAmPm = rx(#"\b(\d{1,2})(?:[:.](\d{2}))?\s*(a\.?m\.?|p\.?m\.?)(?!\w)"#)
    private static let part = rx(#"\b(in the|this)\s+(morning|afternoon|evening)\b|\b(?:at\s+)?(night)\b"#)

    private static let saysTime = rx(#"\d:\d\d|\d\s*[ap]\.?m\b|\b(?:noon|midnight|o'?clock)\b"#)

    private static func ampm(_ s: String?) -> String? {
        guard let s = s?.lowercased() else { return nil }
        return s.hasPrefix("p") ? "pm" : "am"
    }

    private static func rx(_ p: String) -> NSRegularExpression {
        try! NSRegularExpression(pattern: p, options: [.caseInsensitive])
    }

    private static func whole(_ s: String) -> NSRange { NSRange(location: 0, length: (s as NSString).length) }

    /// The first match's groups (nil where a group didn't take part); the match is cut from `s`.
    private static func take(_ re: NSRegularExpression, from s: inout String) -> [String?]? {
        let ns = s as NSString
        guard let m = re.firstMatch(in: s, range: whole(s)) else { return nil }
        let groups: [String?] = (1..<m.numberOfRanges).map {
            let r = m.range(at: $0)
            return r.location == NSNotFound ? nil : ns.substring(with: r)
        }
        s = ns.replacingCharacters(in: m.range, with: " ")
        return groups
    }
}
