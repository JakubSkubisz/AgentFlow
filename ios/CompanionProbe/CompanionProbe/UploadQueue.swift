// Offline queue for captures (ADR 0004, approved by the user 2026-12-12).
//
// Every finished capture is written to the app's private storage first, then uploaded.
// If the phone has no signal (or the server can't be reached), the clip stays on the
// phone and is retried automatically: bounded attempts with growing gaps, plus an
// immediate try whenever the network comes back or the app is opened.
//
// Raw audio rule (CLAUDE.md): a clip is kept only until it has been transcribed, then
// deleted at once. A clip that never makes it is deleted after `keepDays` at the latest.
import Foundation
import Network
import SwiftData

@MainActor
final class UploadQueue {
    static let maxAttempts = 10
    /// Retrying goes on for at least this long, so a night with the Mac asleep or a long trail run
    /// doesn't turn captures into "Failed" (review 2026-12-12, F6). Still bounded: clips go after keepDays.
    static let keepTrying: TimeInterval = 24 * 3600
    static let keepDays: Double = 7
    /// Gap after the n-th failed attempt: 30 s, 1, 2, 4, 8, 16 min, then every 30 min.
    static func backoff(afterFailures n: Int) -> TimeInterval { min(30 * pow(2, Double(max(n - 1, 0))), 1800) }

    enum Outcome {
        case transcript(String)   // text is back (may be empty)
        case queued               // kept on the phone, will retry
        case failed(String)       // won't retry by itself; message for the watch
    }

    /// Number of captures waiting, after every change.
    var onWaitingChanged: ((Int) -> Void)?
    /// A waiting capture was transcribed later, with no Review on the watch (webhooks, ADR 0018).
    var onSavedLater: ((Thought) -> Void)?
    var log: ((String) -> Void)?

    private let context: ModelContext
    private let backend: BackendClient
    private let dir: URL
    private var inFlight = Set<UUID>()
    private var timer: Timer?
    private let monitor = NWPathMonitor()
    private var online = true

    init(context: ModelContext, backend: BackendClient) {
        self.context = context
        self.backend = backend
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        dir = base.appendingPathComponent("pending-audio", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true   // raw audio never goes into iCloud backups
        var d = dir
        try? d.setResourceValues(values)

        monitor.pathUpdateHandler = { [weak self] path in
            Task { @MainActor in
                guard let self else { return }
                let now = path.status == .satisfied
                if now && !self.online {
                    self.log?("Network back: retrying waiting captures")
                    self.retryAllNow()
                    Webhooks.shared.kick()
                    Notion.shared.kick()
                }
                self.online = now
            }
        }
        monitor.start(queue: DispatchQueue(label: "agentflow.netmonitor"))
        if !DemoMode.active { purge() }   // sample data must never touch real clips
    }

    // MARK: Public

    /// A capture just finished: store its audio, then try to upload it right away.
    func captureFinished(_ t: Thought, audio: Data) async -> Outcome {
        do {
            try audio.write(to: file(for: t), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            t.status = .failed
            t.errorMessage = "Couldn't save the recording on the phone."
            try? context.save()
            return .failed("Couldn't save the recording on the phone.")
        }
        t.status = .waiting
        t.nextAttemptAt = Date()
        try? context.save()
        return await attempt(t)
    }

    /// Run whatever is due. Safe to call any time (app opened, timer, network back).
    func kick() {
        Task { await drainDue() }
    }

    /// The user tapped Retry on a failed capture whose audio is still on the phone.
    func retry(_ t: Thought) {
        guard hasAudio(t) else { return }
        t.status = .waiting
        t.attempts = 0
        t.errorMessage = nil
        t.nextAttemptAt = Date()
        try? context.save()
        kick()
    }

    func hasAudio(_ t: Thought) -> Bool { FileManager.default.fileExists(atPath: file(for: t).path) }

    /// The user deleted a thought: its audio goes too.
    func forget(_ t: Thought) { try? FileManager.default.removeItem(at: file(for: t)) }

    var waitingCount: Int {
        let w = Thought.Status.waiting.rawValue
        return (try? context.fetchCount(FetchDescriptor<Thought>(predicate: #Predicate { $0.statusRaw == w }))) ?? 0
    }

    // MARK: Internals

    private func file(for t: Thought) -> URL { dir.appendingPathComponent("\(t.id.uuidString).m4a") }

    private func retryAllNow() {
        for t in waiting() { t.nextAttemptAt = Date() }
        try? context.save()
        kick()
    }

    private func waiting() -> [Thought] {
        let w = Thought.Status.waiting.rawValue
        let d = FetchDescriptor<Thought>(predicate: #Predicate { $0.statusRaw == w },
                                         sortBy: [SortDescriptor(\.createdAt)])
        return (try? context.fetch(d)) ?? []
    }

    private func drainDue() async {
        if DemoMode.active { return }   // sample data: never upload
        if !online { return }           // no network: wait; "network back" retries everything at once
        for t in waiting() where (t.nextAttemptAt ?? .distantPast) <= Date() {
            _ = await attempt(t)
            if t.status == .saved { onSavedLater?(t) }
        }
        scheduleNext()
    }

    private func scheduleNext() {
        timer?.invalidate()
        timer = nil
        guard let next = waiting().compactMap(\.nextAttemptAt).min() else { return }
        let delay = max(next.timeIntervalSinceNow, 1)
        timer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.kick() }
        }
    }

    private func attempt(_ t: Thought) async -> Outcome {
        guard t.status == .waiting, !inFlight.contains(t.id) else { return .queued }
        guard let audio = try? Data(contentsOf: file(for: t)) else {
            t.status = .failed
            t.errorMessage = "The recording was lost on the phone."
            try? context.save()
            onWaitingChanged?(waitingCount)
            return .failed("The recording was lost on the phone.")
        }
        inFlight.insert(t.id)
        defer { inFlight.remove(t.id) }
        t.attempts += 1
        let tries = t.attempts
        do {
            let r = try await backend.uploadAndTranscribe(audio, clientDuration: t.durationSeconds,
                                                          idempotencyKey: t.id.uuidString)
            forget(t)   // transcribed: the raw audio goes now
            let text = r.transcript ?? ""
            if tries > 1 { log?("Uploaded a waiting capture (try \(tries))") }
            t.serverRecordingID = r.id
            t.nextAttemptAt = nil
            let nothingSaid = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            if nothingSaid {
                context.delete(t)   // nothing was said: don't clutter the library (t is not read after this)
            } else {
                t.originalTranscript = text          // exactly as transcribed, never changed
                t.cleanedText = r.cleaned            // tidied copy, if the cleanup passed its check
                t.status = .saved
                t.errorMessage = nil
            }
            try? context.save()
            onWaitingChanged?(waitingCount)
            let rid = r.id, backend = backend
            Task { await backend.ack(rid) }   // stored here, so the server forgets the words
            return .transcript(nothingSaid || t.displayText.isEmpty ? text : t.displayText)
        } catch {
            let message = Coordinator.watchMessage(for: error)
            if !online { t.attempts = max(t.attempts - 1, 0) }   // a try with no network doesn't count
            let stillTrying = t.attempts < Self.maxAttempts || Date().timeIntervalSince(t.createdAt) < Self.keepTrying
            if Self.isRetryable(error) && stillTrying {
                t.nextAttemptAt = Date().addingTimeInterval(Self.backoff(afterFailures: t.attempts))
                t.errorMessage = message
                try? context.save()
                onWaitingChanged?(waitingCount)
                scheduleNext()
                log?("Upload try \(t.attempts) failed (\(error.localizedDescription)); will retry")
                return .queued
            }
            t.status = .failed
            t.nextAttemptAt = nil
            t.errorMessage = t.attempts >= Self.maxAttempts && !message.hasPrefix("Daily speech limit")
                ? "Couldn't send for a day. Tap Retry."
                : message
            try? context.save()
            onWaitingChanged?(waitingCount)
            log?("Upload failed for good: \(error.localizedDescription)")
            return .failed(message)
        }
    }

    /// No signal, server down or busy: worth trying again. Pairing, size and format
    /// problems are not; they need the user.
    static func isRetryable(_ error: Error) -> Bool {
        if error is URLError { return true }
        if let e = error as? APIError {
            if e.body.contains("daily_limit") { return false }   // ADR 0014: kept for a manual Retry later
            return e.status >= 500 || e.status == 429 || e.status == 408
        }
        return false
    }

    /// Delete audio nobody needs: files without a waiting/failed thought, and
    /// anything older than `keepDays`. A failed thought keeps its text, only the audio goes.
    private func purge() {
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.creationDateKey])) ?? []
        let all = (try? context.fetch(FetchDescriptor<Thought>())) ?? []
        var keep = [String: Thought]()
        for t in all where t.status == .waiting || t.status == .failed { keep[t.id.uuidString] = t }
        let cutoff = Date().addingTimeInterval(-Self.keepDays * 86_400)
        for f in files {
            let id = f.deletingPathExtension().lastPathComponent
            let created = (try? f.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? Date()
            guard let t = keep[id], created > cutoff else {
                try? FileManager.default.removeItem(at: f)
                if let t = keep[id], t.status == .waiting {
                    t.status = .failed
                    t.errorMessage = "Not sent within \(Int(Self.keepDays)) days; the recording was deleted."
                }
                continue
            }
            _ = t
        }
        // A waiting thought whose file is gone can't be sent.
        for t in all where t.status == .waiting && !hasAudio(t) {
            t.status = .failed
            t.errorMessage = "The recording was lost on the phone."
        }
        try? context.save()
    }
}
