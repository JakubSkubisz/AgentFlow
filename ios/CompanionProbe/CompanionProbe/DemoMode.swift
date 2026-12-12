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

    /// Scenes: base · saved · ask · waiting · online (each adds to the one before).
    static func seed(_ ctx: ModelContext) {
        guard let scene else { return }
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
}
