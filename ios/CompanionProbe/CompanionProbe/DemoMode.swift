// Demo mode for screenshots and the demo video (scripts/demo-video/). Debug builds
// only, and only when launched with `-AgentFlowDemo <scene>` (simctl launch). It
// uses an in-memory store filled with sample thoughts, so real data is never
// read or changed, and the upload queue is paused so nothing is sent.
import Foundation
import SwiftData

enum DemoMode {
    /// The scene name, or nil when not in demo mode (always nil in release builds).
    static let scene: String? = {
        #if DEBUG
        let a = ProcessInfo.processInfo.arguments
        if let i = a.firstIndex(of: "-AgentFlowDemo"), i + 1 < a.count { return a[i + 1] }
        #endif
        return nil
    }()

    static var active: Bool { scene != nil }

    /// Optional search text to start with (`-AgentFlowDemoSearch <text>`).
    static let search: String = {
        guard active else { return "" }
        let a = ProcessInfo.processInfo.arguments
        if let i = a.firstIndex(of: "-AgentFlowDemoSearch"), i + 1 < a.count { return a[i + 1] }
        return ""
    }()

    /// Open the newest thought's details at launch (`-AgentFlowDemoOpen newest`).
    static let openNewest: Bool = {
        guard active else { return false }
        let a = ProcessInfo.processInfo.arguments
        if let i = a.firstIndex(of: "-AgentFlowDemoOpen"), i + 1 < a.count { return a[i + 1] == "newest" }
        return false
    }()

    /// Scenes: base · saved · ask · waiting · online (each adds to the one before), and
    /// ad0…ad5 for the day-in-the-life ad (scripts/ad-video/).
    static func seed(_ ctx: ModelContext) {
        guard let scene else { return }
        if scene.hasPrefix("ad"), let step = Int(scene.dropFirst(2)) { seedAd(ctx, step: step); return }
        let order = ["base", "saved", "ask", "waiting", "online"]
        let step = order.firstIndex(of: scene) ?? 0
        let now = Date()
        func add(_ text: String, ago: TimeInterval, dest: Thought.Destination = .note,
                 pinned: Bool = false, status: Thought.Status = .saved, secs: Double = 5) {
            let t = Thought(source: "iPhone mic", durationSeconds: secs)
            t.createdAt = now.addingTimeInterval(-ago)
            t.originalTranscript = text
            t.destination = dest
            t.pinned = pinned
            t.status = status
            ctx.insert(t)
        }
        let h: TimeInterval = 3600, d: TimeInterval = 86400
        add("Gift idea for Sam: the trail running vest, size medium.", ago: 2 * d, pinned: true, secs: 4)
        add("Call the bike shop about the rear brake.", ago: 3 * d, secs: 3)
        add("Playlist idea: songs around 170 beats per minute for tempo runs.", ago: d + 2 * h, secs: 6)
        add("Summarise the three apartment listings I saved yesterday.", ago: d, dest: .claude, secs: 5)
        add("Mile four felt easy at 5:10 pace. Try 5:05 next week.", ago: 3 * h, secs: 5)
        if step >= 1 {
            add("Pick up oat milk and book the dentist for Friday.", ago: step == 1 ? 5 : 120, secs: 5.5)
        }
        if step >= 2 {
            add("Run the tests and fix the failing login check.", ago: step == 2 ? 5 : 60, dest: .claudeCode, secs: 4.5)
        }
        if step == 3 {
            let t = Thought(source: "iPhone mic", durationSeconds: 4)
            t.status = .waiting
            t.attempts = 1
            t.errorMessage = "No internet connection."
            ctx.insert(t)
        }
        if step >= 4 {
            add("Refill water at the park fountain on Sunday's long run.", ago: 8, secs: 4)
        }
        try? ctx.save()
    }

    /// One day, as in the ad: each step adds the next capture (times are today's).
    private static func seedAd(_ ctx: ModelContext, step: Int) {
        let cal = Calendar.current
        func at(_ h: Int, _ m: Int, daysAgo: Int = 0) -> Date {
            let day = cal.date(byAdding: .day, value: -daysAgo, to: Date())!
            return cal.date(bySettingHour: h, minute: m, second: 0, of: day)!
        }
        @discardableResult
        func add(_ said: String, _ when: Date, dest: Thought.Destination = .note, route: String? = nil,
                 result: String? = nil, secs: Double = 5, pinned: Bool = false, addedBy: String? = nil) -> Thought {
            let t = Thought(source: addedBy.map { "Added by \($0)" } ?? "Garmin + iPhone mic", durationSeconds: secs)
            t.createdAt = when
            t.originalTranscript = said
            t.status = .saved
            t.destination = dest
            t.pinned = pinned
            t.addedBy = addedBy
            if let route, let m = VoiceRoute.parse(said) { t.routeRaw = route; t.routedText = m.text }
            if let result { t.result = result; t.askStateRaw = "answered" }
            ctx.insert(t)
            return t
        }
        add("Gift idea for Sam: the trail running vest, size medium.", at(19, 5, daysAgo: 2), secs: 4, pinned: true)
        add("Call the bike shop about the rear brake.", at(12, 40, daysAgo: 1), secs: 3)
        add("Playlist idea: songs around 170 beats per minute for tempo runs.", at(7, 20, daysAgo: 1), secs: 6)
        if step >= 1 {
            add("Notion, offsite idea: a sunrise trail run, then breakfast together at the lake.", at(6, 42),
                dest: .notion, route: "notion", result: "Saved to Notion", secs: 6)
        }
        if step >= 2 {
            add("Claude, what should I eat after a tempo run?", at(8, 10), dest: .claude, route: "claude",
                result: "Aim for carbs plus protein within about an hour, roughly 3 to 1.\n\n- **Greek yogurt** with fruit and granola\n- **Eggs on toast** with a banana\n- A **smoothie**: milk, banana, oats, peanut butter\n\nDrink around 500 ml of water, more if it was hot.",
                secs: 4)
        }
        if step >= 3 {
            add("Ask Claude Code to fix the failing login test.", at(10, 30), dest: .claudeCode, route: "claudeCode",
                result: "Fixed the failing login test.\n\nThe session check compared the expiry with `<` instead of `<=`, so a token expiring in the current second was rejected.\n\n- Changed `src/auth/session.ts` and `session.test.ts`\n- You allowed `npm test` from your watch: **148 passed**",
                secs: 4)
        }
        if step >= 4 {
            add("Type on my Mac, hi Sam, running ten minutes late. Start without me.", at(13, 15), dest: .mac, route: "mac",
                result: "Typed at your Mac's cursor.", secs: 5)
        }
        if step >= 5 {
            add("Buy batteries for the headlamp.", at(18, 32), secs: 0, addedBy: "Claude")
        }
        try? ctx.save()
    }
}
