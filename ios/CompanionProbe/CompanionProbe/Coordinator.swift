import Foundation
import SwiftData
import SwiftUI

/// Ties the watch link, recorder and backend together.
/// Watch -> phone:  {"cmd": "start" | "stop" | "ping", "t": ms}
/// Phone -> watch:  {"type": "state" | "transcript" | "error", "text": String}
@MainActor
final class Coordinator: ObservableObject {
    /// The URL baked in at build time (AGENTFLOW_SERVER_URL build setting; not a secret) wins whenever
    /// it differs from the one baked into the previous build, so a rebuild for a new tunnel needs no
    /// typing. Otherwise a URL the user typed in the app is kept.
    @Published var serverURL: String = {
        let d = UserDefaults.standard
        let raw = Bundle.main.object(forInfoDictionaryKey: "AgentFlowDefaultServerURL") as? String ?? ""
        let baked = raw.hasPrefix("https://") ? raw : ""
        if !baked.isEmpty && baked != d.string(forKey: "bakedServerURL") {
            d.set(baked, forKey: "bakedServerURL")
            d.set(baked, forKey: "serverURL")
            return baked
        }
        if let saved = d.string(forKey: "serverURL"), !saved.isEmpty { return saved }
        return baked
    }() {
        didSet { UserDefaults.standard.set(serverURL, forKey: "serverURL"); backend.baseURL = URL(string: serverURL) }
    }
    @Published var watchStatus = "No watch selected"
    @Published var pairingCode: String?
    @Published var isPaired = false
    /// Phase 5 (ADR 0012): signed in with email. nil = not signed in yet.
    @Published var accountID: String?
    @Published var isRecording = false
    /// Armed mode (ADR 0003): the mic session runs in the background so the watch works
    /// with the phone locked. `keepArmed` is the user's choice and survives relaunches;
    /// `isArmed` is whether it is actually running right now.
    /// On by default: the app arms itself whenever it is opened, unless the user switched it off.
    @Published var keepArmed = UserDefaults.standard.object(forKey: "keepArmed") as? Bool ?? true {
        didSet { UserDefaults.standard.set(keepArmed, forKey: "keepArmed") }
    }
    @Published var isArmed = false
    @Published var armNote = ""
    @Published var lastTranscript = ""
    /// How this user reaches Claude (ADR 0010); nil until chosen in onboarding.
    @Published var claudeAccess: ClaudeAccess? = ClaudeAccess.current
    /// ADR 0027: Claude Code's folders on the Mac (the first is the default), cached between launches.
    @Published var macProjects: [String] = UserDefaults.standard.stringArray(forKey: "macProjects") ?? []

    func setClaudeAccess(_ a: ClaudeAccess?) {
        ClaudeAccess.current = a
        claudeAccess = a
        append("claude access: \(a?.rawValue ?? "not set")")
    }
    @Published var log: [String] = []

    private let link = WatchLink()
    private let recorder = Recorder()
    private let armedMic = ArmedMic()
    /// The capture in progress uses the armed mic (else the foreground-only Recorder).
    private var usingArmed = false
    let backend = BackendClient()
    private var stopRequestedAt: Date?
    /// Thoughts library (ADR 0004): every finished capture is saved here.
    private let thoughts: ModelContext
    let queue: UploadQueue
    /// The capture the watch is reviewing; Save / Ask / Redo apply to it.
    private var lastThought: Thought?
    /// After Redo on the watch: the capture being replaced, kept until the new one is saved.
    private var replacing: (thought: Thought, at: Date)?
    @Published var waitingCount = 0

    init(thoughts: ModelContext) {
        self.thoughts = thoughts
        queue = UploadQueue(context: thoughts, backend: backend)
        // A capture still "transcribing" at launch was cut off when the app last closed.
        let stuck = Thought.Status.transcribing.rawValue
        if let left = try? thoughts.fetch(FetchDescriptor<Thought>(predicate: #Predicate { $0.statusRaw == stuck })) {
            for t in left { t.status = .failed; t.errorMessage = "App closed before the text came back." }
            try? thoughts.save()
        }
        backend.baseURL = URL(string: serverURL)
        isPaired = backend.token != nil
        accountID = backend.accountID
        Task { await backend.rotateIfOld() }
        link.onStatus = { [weak self] s in
            DiagLog.write("watch link: \(s)")
            Task { @MainActor in self?.watchStatus = s }
        }
        // Heartbeat while running: if these stop, iOS suspended or closed the app.
        heartbeat = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                DiagLog.write("heartbeat: armed=\(self.isArmed) wanted=\(self.keepArmed) state=\(UIApplication.shared.applicationState.rawValue)")
            }
        }
        link.onMessage = { [weak self] m in Task { @MainActor in self?.handleWatch(m) } }
        link.restore()
        queue.log = { [weak self] line in self?.append(line) }
        queue.onWaitingChanged = { [weak self] n in self?.waitingChanged(n) }
        queue.onSavedLater = { t in
            Webhooks.shared.thoughtSaved(t)
            ThoughtSync.shared.changed(t)
            if Notion.shared.alsoNotes && Notion.shared.ready { Task { _ = await Notion.shared.save(t) } }
        }
        Notion.shared.backend = backend
        ThoughtSync.shared.backend = backend
        ThoughtSync.shared.context = thoughts
        waitingCount = queue.waitingCount
        queue.kick()
        recorder.onAutoStop = { [weak self] in
            Task { @MainActor in self?.append("30 s limit reached"); self?.stop() }
        }
        armedMic.onAutoStop = { [weak self] in
            Task { @MainActor in self?.append("30 s limit reached"); self?.stop() }
        }
        armedMic.onStateChange = { [weak self] armed, reason in
            Task { @MainActor in self?.armedStateChanged(armed, reason) }
        }
        recorder.requestPermission { [weak self] ok in
            guard let self else { return }
            if !ok { self.append("Microphone permission denied"); return }
            if self.keepArmed && UIApplication.shared.applicationState == .active { self.arm() }
        }
        // iOS only lets the mic start while the app is active, so arm on every activation,
        // including the first launch (SwiftUI's scenePhase change isn't sent reliably then).
        activeObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in Task { @MainActor in self?.appBecameActive() } }
    }
    private var activeObserver: NSObjectProtocol?
    private var heartbeat: Timer?

    // MARK: Armed mode

    func setArmed(_ on: Bool) {
        keepArmed = on
        if on { arm() } else {
            if usingArmed && isRecording { cancelRecording() }
            armedMic.disarm(); isArmed = false; armNote = "Off"; append("Mic disarmed")
        }
    }

    /// An agent's answer arrived: tell the webhook, sync it, and (if chosen) save it to Notion.
    private func answered(_ t: Thought) {
        Webhooks.shared.agentResult(t, ok: true)
        ThoughtSync.shared.changed(t)
        if (t.destination == .claude || t.destination == .claudeCode) && Notion.shared.alsoAnswers && Notion.shared.ready {
            Task {
                let r = await Notion.shared.save(t)
                if case .saved = r { append("notion: answer saved") }
            }
        }
    }

    /// Call when the app comes to the foreground: the only moment iOS lets us (re)start the mic.
    func appBecameActive() {
        refreshProjects()
        Webhooks.shared.kick()
        Notion.shared.kick()
        ThoughtSync.shared.kick()
        queue.kick()
        if waitingCount > 0 { sendWaiting(waitingCount, force: true) }
        guard keepArmed, !armedMic.isArmed else { return }
        arm()
    }

    private func waitingChanged(_ n: Int) {
        waitingCount = n
        // During the capture the watch is waiting on, its outcome message carries the count.
        if !liveCapture { sendWaiting(n) }
    }
    private var liveCapture = false

    /// Connect IQ messages go one at a time (~1.1 s each with the app in the background),
    /// so only tell the watch when the count actually changes; otherwise it delays the transcript.
    private var lastSentWaiting = 0
    private func sendWaiting(_ n: Int, force: Bool = false) {
        guard force || n != lastSentWaiting else { return }
        lastSentWaiting = n
        link.send(["type": "state", "text": "waiting", "n": n])
    }

    private func arm() {
        do {
            if armedMic.isArmed { return }
            try armedMic.arm()
            isArmed = true
            armNote = "Armed. You can lock your phone."
            append("Mic armed")
        } catch {
            isArmed = false
            armNote = "Couldn't arm: \(error.localizedDescription)"
            append("Arm failed: \(error.localizedDescription)")
        }
    }

    private func armedStateChanged(_ armed: Bool, _ reason: String) {
        isArmed = armed
        append(reason)
        if armed { armNote = "Armed. You can lock your phone."; return }
        armNote = "Paused: \(reason). Open this app to re-arm."
        if usingArmed && isRecording {   // the capture was lost with the mic
            isRecording = false
            usingArmed = false
            reportError("Mic interrupted", watchText: "Phone mic was interrupted. Try again.")
        }
    }

    func handleOpenURL(_ url: URL) { link.handleOpenURL(url) }
    func selectWatch() { link.showDeviceSelection() }

    // MARK: Pairing (same server-confirmed flow as the watch)

    func pair() {
        Task {
            do {
                let p = try await backend.startPairing(label: "iphone")
                pairingCode = p.code
                append("Confirm code \(p.code) on the server")
                for _ in 0..<100 {
                    try await Task.sleep(nanoseconds: 3_000_000_000)
                    if try await backend.claim(p) { isPaired = true; pairingCode = nil; append("Paired"); return }
                }
                append("Pairing timed out")
            } catch { append("Pairing failed: \(error.localizedDescription)") }
            pairingCode = nil
        }
    }

    func unpair() { backend.signOut(); isPaired = false; accountID = nil }

    func signedIn() { isPaired = backend.token != nil; accountID = backend.accountID }

    // MARK: Push-to-talk

    func toggleRecording() { isRecording ? stop() : start() }

    private func handleWatch(_ m: [String: Any]) {
        let cmd = m["cmd"] as? String
        if cmd != "away" { watchAway = false }      // any other message: AgentFlow is open on the watch
        switch cmd {
        case "start": append("watch: start"); start()
        case "stop": append("watch: stop"); stop(fromWatch: true)
        case "cancel": append("watch: cancel"); cancelRecording()
        case "ping":
            append("watch: ping")
            link.send(["type": "state", "text": "pong", "n": waitingCount])
            resumeWatch(open: (m["open"] as? Int) == 1)
        case "away": watchAway = true; append("watch: left AgentFlow (the phone buzzes it when needed)")
        case "seen": unseen = nil
        case "dest": setDestination(m["d"] as? String)
        case "redo": redoRequested()
        case "askCancel": cancelAsk()
        case "approve": decideApproval(m)
        default: append("watch: unknown message")
        }
    }

    private func start() {
        guard !isRecording else { return }
        if let r = replacing, Date().timeIntervalSince(r.at) > 15 { replacing = nil }  // only the capture right after Redo replaces
        defer { if !isRecording { finishRedo(saved: false) } }   // the mic didn't start: keep the previous capture
        guard isPaired else { reportError("Phone not paired"); return }
        do {
            if armedMic.isArmed {
                try armedMic.beginCapture()
                usingArmed = true
            } else if UIApplication.shared.applicationState == .active {
                try recorder.start()
                usingArmed = false
            } else {
                // iOS won't start the mic from the background (ADR 0003).
                reportError("Not armed and app in background",
                            watchText: "Phone mic not armed. Open the iPhone app.")
                return
            }
            backend.warmUp()
            isRecording = true
            link.send(["type": "state", "text": "recording"])
            append("Recording…")
        } catch { reportError("Mic: \(error.localizedDescription)") }
    }

    /// Review on the watch: Save (note) or Ask (an agent): Claude (Phase 3) or Claude Code
    /// on the user's Mac through the desktop bridge (Phase 4).
    private func setDestination(_ raw: String?) {
        guard let t = lastThought, let raw, let d = Thought.Destination(rawValue: raw) else { return }
        t.destination = d
        try? thoughts.save()
        append("watch: \(d == .note ? "saved as a note" : "ask \(d.label)")")
        Webhooks.shared.thoughtSaved(t)
        ThoughtSync.shared.changed(t)
        if d == .claude { askAgent(t, agent: "claude") }
        if d == .claudeCode { askAgent(t, agent: "claude_code") }
        if d == .mac { askAgent(t, agent: "dictate") }
        if d == .notion { saveToNotion(t) }
        if d == .reminder { addReminder(t) }
        if d == .note && Notion.shared.alsoNotes && Notion.shared.ready { Task { _ = await Notion.shared.save(t) } }
    }

    /// Watch: Send to → Notion (ADR 0019). The phone makes the page and tells the watch.
    private func saveToNotion(_ t: Thought) {
        Task {
            switch await Notion.shared.save(t) {
            case .saved:
                t.result = "Saved to Notion"; t.askStateRaw = "answered"; try? thoughts.save()
                ThoughtSync.shared.changed(t)
                append("notion: page saved")
                link.send(["type": "answer", "text": "Saved to Notion"])
            case .queued:
                t.result = "Waiting to save to Notion"; try? thoughts.save()
                append("notion: queued")
                link.send(["type": "answer", "text": "Saved on your phone. Goes to Notion when it can."])
            case .failed(let why):
                t.askStateRaw = "failed"; t.askError = why; try? thoughts.save()
                append("notion: \(why)")
                link.send(["type": "askError", "text": String(why.prefix(120))])
            }
        }
    }

    /// Watch: a spoken "Remind me …", confirmed on Review (ADR 0026). The phone adds it to the
    /// Reminders app with an alert at the time shown on the watch.
    func addReminder(_ t: Thought) {
        Task {
            let title = t.routedText.flatMap { $0.isEmpty ? nil : $0 } ?? t.displayText
            let when = ReminderParse.describe(t.reminderDue)
            switch await Reminders.shared.add(title: title, due: t.reminderDue, notes: "You said: \(t.originalTranscript)") {
            case .added:
                t.result = "Reminder set · \(when)"; t.askStateRaw = "answered"; t.askError = nil
                try? thoughts.save()
                ThoughtSync.shared.changed(t)
                append("reminder: added (\(when))")
                link.send(["type": "answer", "text": ReminderParse.answer(t.reminderDue)])
            case .notAllowed:
                let why = "Allow Reminders: open AgentFlow on your iPhone, Setup → Reminders."
                t.askStateRaw = "failed"; t.askError = why; try? thoughts.save()
                append("reminder: not allowed")
                link.send(["type": "askError", "text": why])
            case .failed(let why):
                t.askStateRaw = "failed"; t.askError = why; try? thoughts.save()
                append("reminder: \(why)")
                link.send(["type": "askError", "text": String(why.prefix(120))])
            }
        }
    }

    // MARK: Ask Claude / Claude Code (Phase 3, ADR 0008; Phase 4, ADR 0009)

    private var asking: (thought: Thought, taskID: String?)?
    private var askCancelled = false
    // Walk away (ADR 0027): the watch may leave its Working screen; the task keeps going here.
    private var watchAway = false                   // the watch said AgentFlow closed there ("away")
    private var pendingApproval: [String: Any]?     // the approval the watch should show when it's back
    private var pendingApprovalUntil = Date.distantPast
    private var running: (agent: String, step: String?, started: Date)?   // for "working" on reopen
    private var unseen: (text: String, ok: Bool, agent: String, at: Date)? // a result the watch hasn't shown
    private var shownApprovalID: String?
    private var directAsk: Task<Void, Never>?

    /// Sends the transcript, exactly as spoken, to an agent through the server and relays
    /// what comes back: progress and permission prompts (Claude Code) to the watch, the
    /// answer to the watch (short) and to Thoughts (full). Every wait is bounded.
    private func askAgent(_ t: Thought, agent: String) {
        let code = agent == "claude_code"
        let name = code ? "Claude Code" : agent == "dictate" ? "Your Mac" : "Claude"
        let watchName = code ? "Claude Code" : agent == "dictate" ? "Mac" : "Claude"   // Session.askAgent
        let deadline: TimeInterval = code ? 20 * 60 : agent == "dictate" ? 45 : 90
        // The cleaned text when there is one: the user saw it on the watch before choosing Ask
        // (ADR 0011). The original stays in Thoughts.
        let prompt = t.displayText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard asking == nil else { askFailed(t, "Already asking. Wait for the answer.", log: "ask: busy"); return }
        guard !prompt.isEmpty else { askFailed(t, "Nothing to ask.", log: "ask: empty transcript"); return }
        if agent == "claude" {
            switch claudeAccess {
            case nil:
                askFailed(t, "Choose how to use Claude in the phone's Setup.", log: "ask: claude access not set"); return
            case .apiKey:
                askDirect(t, prompt: prompt); return
            case .plan:
                break   // through the server to Claude Code on the user's Mac
            }
        }
        asking = (t, nil)
        askCancelled = false
        shownApprovalID = nil
        running = (watchName, nil, Date()); pendingApproval = nil; unseen = nil
        t.askStateRaw = "asking"; t.askError = nil; t.result = nil
        try? thoughts.save()
        if code { Notifier.requestPermissionOnce() }
        let key = "ask-\(t.id.uuidString.prefix(13))-\(Int(Date().timeIntervalSince1970))"
        let started = Date()
        Task {
            do {
                var task = try await backend.createTask(agent: agent, prompt: prompt, key: key,
                                                        recordingID: t.serverRecordingID,
                                                        project: code ? t.project : nil)
                if code, let folder = task.project {
                    running?.step = "Starting in \(folder)"
                    toWatch(["type": "step", "text": String("Starting in \(folder)".prefix(60))])
                }
                asking?.taskID = task.id
                t.taskID = task.id
                try? thoughts.save()
                append("ask \(name): task \(task.id.prefix(8)) \(task.status)")
                var misses = 0
                var lastStep: String?
                while !task.finished {
                    if askCancelled { await backend.cancelTask(task.id); return }
                    if Date().timeIntervalSince(started) > deadline {
                        await backend.cancelTask(task.id)
                        askFailed(t, "\(name) took too long. Stopped.", log: "ask: timed out")
                        return
                    }
                    if let step = task.step, step != lastStep {
                        lastStep = step
                        running?.step = step
                        toWatch(["type": "step", "text": String(step.prefix(60))])
                    }
                    if task.approval == nil { pendingApproval = nil }     // answered, expired or gone
                    if let a = task.approval, a.id != shownApprovalID {
                        shownApprovalID = a.id
                        append("ask: approval \(a.id.prefix(8)) for \(a.tool)")
                        // The real command or path (≤120 characters; longer ones count as risky on the server).
                        let msg: [String: Any] = ["type": "approval", "id": a.id, "text": String((a.title ?? a.tool).prefix(120)),
                                                  "secs": a.expires_in_s ?? 120,
                                                  "risky": a.risky == true ? 1 : 0, "always": a.can_always == true ? 1 : 0]
                        pendingApproval = msg
                        pendingApprovalUntil = Date().addingTimeInterval(TimeInterval(a.expires_in_s ?? 120))
                        toWatch(msg)
                        callWatch(title: "\(name) needs your OK", body: a.title ?? a.tool, id: a.id, notify: true)
                    }
                    try? await Task.sleep(for: .milliseconds(task.status == "queued" ? 700 : 1000))
                    do { task = try await backend.getTask(task.id); misses = 0 }
                    catch {   // brief network blips: keep polling, but not forever
                        misses += 1
                        if misses >= 5 { throw error }
                    }
                }
                let secs = String(format: "%.1f", Date().timeIntervalSince(started))
                switch task.status {
                case "completed":
                    t.result = task.answer
                    t.answerModel = task.model
                    t.costUSD = task.cost_usd
                    t.askStateRaw = "answered"
                    try? thoughts.save()
                    answered(t)
                    append("ask \(name): done in \(secs) s\(task.cost_usd.map { String(format: ", $%.3f", $0) } ?? "")")
                    let summary = String((task.summary ?? "Done").prefix(120))
                    toWatch(["type": "answer", "text": summary])
                    asking = nil
                    runEnded(agent: watchName, name: name, text: summary, ok: true, id: task.id, notify: code)
                    await backend.ackTask(task.id)
                case "cancelled":
                    t.askStateRaw = "cancelled"; try? thoughts.save()
                    asking = nil
                    running = nil; pendingApproval = nil
                    append("ask: cancelled")
                default:
                    t.costUSD = task.cost_usd
                    askFailed(t, task.error ?? "\(name) couldn't finish. Try again.", log: "ask: failed after \(secs) s")
                    await backend.ackTask(task.id)
                }
            } catch {
                if askCancelled { return }
                let text: String
                if let e = error as? APIError, e.status == 503 { text = "Your Mac isn't connected. Start AgentFlow on the Mac." }
                else if let e = error as? APIError, e.status == 403 { text = "Ask isn't allowed for this phone yet." }
                else if let e = error as? APIError, e.status == 429 { text = "Too many requests. Wait a bit." }
                else { text = Self.watchMessage(for: error).replacingOccurrences(of: "Upload failed", with: "Couldn't ask") }
                askFailed(t, text, log: "ask: \(error.localizedDescription)")
            }
        }
    }

    /// Ask Claude with the user's own API key, straight from this iPhone (ADR 0010).
    private func askDirect(_ t: Thought, prompt: String) {
        guard let key = APIKeyStore.load() else {
            askFailed(t, "No API key saved. Add one in the phone's Setup.", log: "ask: no api key"); return
        }
        asking = (t, nil)
        askCancelled = false
        running = ("Claude", nil, Date()); pendingApproval = nil; unseen = nil   // ADR 0027
        t.askStateRaw = "asking"; t.askError = nil; t.result = nil
        try? thoughts.save()
        let started = Date()
        append("ask Claude: direct with your API key")
        directAsk = Task {
            do {
                let a = try await DirectClaude.ask(prompt, key: key)
                if askCancelled || Task.isCancelled { return }
                t.result = a.answer
                t.answerModel = a.model
                t.costUSD = a.costUSD
                t.askStateRaw = "answered"
                try? thoughts.save()
                answered(t)
                append("ask Claude: done in \(String(format: "%.1f", Date().timeIntervalSince(started))) s (your API key)")
                let summary = String(a.watch.prefix(120))
                toWatch(["type": "answer", "text": summary])
                asking = nil
                runEnded(agent: "Claude", name: "Claude", text: summary, ok: true, id: t.id.uuidString, notify: false)
            } catch {
                if askCancelled || Task.isCancelled { return }
                let text = (error as? DirectClaude.Failure)?.message ?? "Couldn't reach Claude. Check your connection."
                askFailed(t, text, log: "ask direct: \(text)")
            }
        }
    }

    private func askFailed(_ t: Thought, _ text: String, log: String) {
        t.askStateRaw = "failed"; t.askError = text
        try? thoughts.save()
        Webhooks.shared.agentResult(t, ok: false)
        let current = asking?.thought === t        // not "Already asking", which is about another task
        if current { asking = nil }
        append(log)
        toWatch(["type": "askError", "text": String(text.prefix(120))])
        if current, let r = running {
            runEnded(agent: r.agent, name: r.agent == "Mac" ? "Your Mac" : r.agent, text: String(text.prefix(120)),
                     ok: false, id: t.id.uuidString, notify: r.agent == "Claude Code")
        }
    }

    /// ADR 0027: task messages go to the watch only while AgentFlow is open there. Garmin keeps
    /// messages for a closed app and hands them over when it opens, by then out of date; the
    /// approval or result is sent again, current, when the watch says it's back (resumeWatch).
    private func toWatch(_ msg: [String: Any]) {
        if !watchAway { link.send(msg) }
    }

    /// ADR 0027: a task ended. Keep the result for a watch that wasn't looking (sent again when
    /// AgentFlow opens, until the watch says it showed it), and buzz the watch if it left:
    /// always for Claude Code, which runs long; for the others only when the watch is away.
    private func runEnded(agent: String, name: String, text: String, ok: Bool, id: String, notify: Bool) {
        running = nil; pendingApproval = nil
        unseen = (text, ok, agent, Date())
        callWatch(title: ok ? "\(name) finished" : "\(name) stopped", body: text, id: "done-\(id)",
                  notify: notify || watchAway)
    }

    /// ADR 0027: something needs the user. The iPhone notification is mirrored to the watch by
    /// Garmin Connect; when the watch has left AgentFlow, the phone also asks it to open the app
    /// (Garmin shows a prompt), so one press gets back to the approval or the answer.
    private func callWatch(title: String, body: String, id: String, notify: Bool) {
        if notify { Notifier.post(title: title, body: body, id: id) }
        askWatchToOpen(attempt: 1)
    }

    /// ADR 0027: ask Garmin to show "open AgentFlow?" on the watch. On the FR265 (hardware,
    /// 2026-12-13) a request about 3 s after AgentFlow closed came back PromptNotDisplayed ("the
    /// device ... chose not to display a message prompt", IQConstants.h). So ask once more 30 s
    /// later, if the watch is still away and something still waits for it. Two tries at most.
    private func askWatchToOpen(attempt: Int) {
        guard watchAway else { return }
        link.openApp { [weak self] r in
            Task { @MainActor in
                guard let self else { return }
                self.append("asked the watch to open AgentFlow (try \(attempt)): \(r)")
                guard attempt == 1, r.contains("PromptNotDisplayed") else { return }
                try? await Task.sleep(for: .seconds(30))
                if self.watchAway && (self.pendingApproval != nil || self.unseen != nil) {
                    self.askWatchToOpen(attempt: 2)
                }
            }
        }
    }

    /// ADR 0027: AgentFlow opened on the watch (open) or came back to Home. Show it what needs it:
    /// a waiting approval first, then the running task (only when it just opened), else a result
    /// it hasn't shown yet (for up to an hour).
    private func resumeWatch(open: Bool) {
        if open { refreshProjects() }
        let left = Int(pendingApprovalUntil.timeIntervalSinceNow)
        if var p = pendingApproval, left > 3 {
            p["secs"] = left
            link.send(p)
        } else if open, asking != nil, let r = running {
            link.send(["type": "working", "agent": r.agent, "text": String((r.step ?? "").prefix(60)),
                       "secs": Int(Date().timeIntervalSince(r.started))])
        } else if let u = unseen, Date().timeIntervalSince(u.at) < 3600 {
            link.send(["type": u.ok ? "answer" : "askError", "text": u.text, "agent": u.agent])
        } else if open, asking == nil {
            link.send(["type": "idle"])       // nothing running, nothing missed
        }
    }

    /// ADR 0027: the folders Claude Code may use on the Mac, for "Claude Code in <folder>, …".
    func refreshProjects() {
        guard isPaired else { return }
        Task {
            if let names = try? await backend.macProjects(), !names.isEmpty, names != macProjects {
                macProjects = names
                UserDefaults.standard.set(names, forKey: "macProjects")
            }
        }
    }

    /// Watch pressed Back while waiting: stop waiting and cancel on the server.
    private func cancelAsk() {
        guard let a = asking else { return }
        askCancelled = true
        asking = nil
        running = nil; pendingApproval = nil
        directAsk?.cancel(); directAsk = nil
        a.thought.askStateRaw = "cancelled"
        try? thoughts.save()
        append("watch: ask cancelled")
        if let id = a.taskID { Task { await backend.cancelTask(id) } }
    }

    /// Watch answered a Claude Code permission prompt. Only a person decides (ADR 0009).
    private func decideApproval(_ m: [String: Any]) {
        guard let taskID = asking?.taskID, let aid = m["id"] as? String else { return }
        pendingApproval = nil
        // allow: 0 deny, 1 allow once, 2 always allow this exact command in this folder (Phase 5)
        let raw = m["allow"] as? Int ?? ((m["allow"] as? Bool ?? false) ? 1 : 0)
        let decision = raw == 2 ? "always" : raw == 1 ? "allow" : "deny"
        let sure = (m["sure"] as? Int ?? 0) == 1
        append("watch: \(decision)\(sure ? " (sure)" : "") \(aid.prefix(8))")
        Notifier.clear(id: aid)
        Task {
            do { try await backend.decide(taskID: taskID, approvalID: aid, decision: decision, sure: sure) }
            catch let e as APIError where e.status == 409 && e.body.contains("confirm_risky") {
                // An older watch app skipped "Are you sure?": say so instead of waiting silently.
                append("approval refused: risky command needs Are you sure? (old watch app?)")
                link.send(["type": "step", "text": "Not run: update the watch app"])
                Notifier.post(title: "Risky command not run",
                              body: "It needs “Are you sure?” on the watch. Update the AgentFlow watch app.", id: aid)
            }
            catch { append("approval send failed: \(error.localizedDescription)") }
        }
    }

    /// Review on the watch: Redo records again. The capture it replaces stays until the new one
    /// is saved, so a Redo pressed by mistake (then Back, no signal, or nothing said) loses nothing.
    /// (Since 2026-12-13 Redo is one press: the hardware test found the "press again" step unwanted.)
    private func redoRequested() {
        guard let t = lastThought, t.status == .saved else { return }
        replacing = (t, Date())
        lastThought = nil
        append("watch: redo, previous capture kept until the new one is saved")
    }

    /// The capture after a Redo ended. Saved: the one it replaces goes now. Otherwise both stay.
    private func finishRedo(saved: Bool) {
        guard let old = replacing?.thought else { return }
        replacing = nil
        guard saved else { append("redo: previous capture kept"); return }
        queue.forget(old)
        ThoughtSync.shared.deleted(old.id)
        thoughts.delete(old)
        try? thoughts.save()
        append("redo: previous capture replaced")
    }

    /// Watch pressed Back while recording: stop and throw the audio away, no upload.
    private func cancelRecording() {
        guard isRecording else { return }
        isRecording = false
        finishRedo(saved: false)
        if usingArmed { armedMic.cancelCapture() } else { _ = try? recorder.stop() }
        link.send(["type": "state", "text": "cancelled"])
        append("Recording cancelled")
    }

    /// `fromWatch`: the watch already shows "Transcribing" by itself, so don't send it a
    /// "transcribing" message; Connect IQ messages go one at a time and the transcript
    /// would have to wait behind it (seen as ~2.8 s phone→watch in the diagnostics log).
    private func stop(fromWatch: Bool = false) {
        guard isRecording else { return }
        isRecording = false
        stopRequestedAt = Date()
        let audio: Data, duration: TimeInterval
        do { (audio, duration) = try usingArmed ? armedMic.endCapture() : recorder.stop() } catch {
            finishRedo(saved: false)
            reportError(error.localizedDescription); return
        }
        append(String(format: "Uploading %d B (%.1fs)", audio.count, duration))
        if !fromWatch { link.send(["type": "state", "text": "transcribing"]) }
        let thought = Thought(source: "iPhone mic", durationSeconds: duration)
        thoughts.insert(thought)
        try? thoughts.save()
        lastThought = thought
        Task {
            liveCapture = true
            let outcome = await queue.captureFinished(thought, audio: audio)
            liveCapture = false
            switch outcome {
            case .transcript(let text):
                lastTranscript = text
                if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { lastThought = nil }
                finishRedo(saved: lastThought != nil)       // nothing said: keep the one it would replace
                let ms = Int(Date().timeIntervalSince(stopRequestedAt ?? Date()) * 1000)
                append("stop→transcript \(ms) ms")
                // Keep watch messages small; the SDK asks for minimal message sizes.
                let tidied = (lastThought?.cleanedText).map { !$0.isEmpty } ?? false
                var msg: [String: Any] = ["type": "transcript", "text": String(text.prefix(400)), "cleaned": tidied ? 1 : 0]
                // Voice routing (ADR 0021): "Notion, …" suggests a destination; Review confirms it.
                if let t = lastThought, let m = VoiceRoute.parse(t.cleanedText.flatMap { $0.isEmpty ? nil : $0 } ?? t.originalTranscript) {
                    t.routeRaw = m.destination.rawValue
                    t.routedText = m.text
                    t.reminderDue = m.due
                    try? thoughts.save()
                    msg["text"] = String(m.text.prefix(400))
                    if m.destination == .reminder {      // ADR 0026: Review shows what it will set
                        msg["text"] = String(m.text.prefix(300)) + "\n" + ReminderParse.describe(m.due)
                    }
                    if m.destination == .claudeCode {    // ADR 0027: "Claude Code in <folder>, …"
                        let p = VoiceRoute.project(in: m.text, names: macProjects)
                        t.project = p?.project
                        if let p { t.routedText = p.text }
                        try? thoughts.save()
                        let folder = t.project ?? macProjects.first
                        msg["text"] = String((p?.text ?? m.text).prefix(300)) + (folder.map { "\nin \($0)" } ?? "")
                        refreshProjects()
                    }
                    msg["route"] = VoiceRoute.watchName(m.destination)
                    append("voice route: \(m.destination.label)")
                }
                link.send(msg) { [weak self] res in
                    Task { @MainActor in self?.append("sent to watch: \(res)") }
                }
            case .queued:
                finishRedo(saved: false)                    // not transcribed yet: keep both
                append("No signal: capture kept on the phone, will send later")
                lastSentWaiting = queue.waitingCount
                link.send(["type": "state", "text": "queued", "n": lastSentWaiting])
            case .failed(let message):
                finishRedo(saved: false)
                reportError("Upload failed: \(message)", watchText: message)
            }
            if case .queued = outcome {} else { sendWaiting(queue.waitingCount) }  // no-op unless it changed
        }
    }

    /// Plain words for the watch screen; the technical detail stays in the phone log.
    static func watchMessage(for error: Error) -> String {
        if let e = error as? APIError {
            switch e.status {
            case 401, 403: return "Phone not paired with the server. Pair again in the iPhone app."
            case 413: return "Recording too long. Try a shorter one."
            case 429 where e.body.contains("daily_limit"):
                return "Daily speech limit reached. Saved on your phone: tap Retry later."
            case 429: return "Too many tries. Wait a minute."
            case 502, 503, 504, 530: return "Server not reachable. Is your computer on?"
            default: return "Server error. Try again."
            }
        }
        if let e = error as? URLError {
            switch e.code {
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed:
                return "Phone has no internet."
            case .timedOut: return "Server took too long. Try again."
            case .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed:
                return "Server not reachable. Is your computer on?"
            default: break
            }
        }
        return "Upload failed. Try again."
    }

    private func reportError(_ text: String, watchText: String? = nil) {
        append(text)
        link.send(["type": "error", "text": String((watchText ?? text).prefix(120))])
    }

    private func append(_ line: String) {
        if !line.hasPrefix("Confirm code") { DiagLog.write(line) }   // pairing codes stay out of the file
        let ts = Date().formatted(date: .omitted, time: .standard)
        log.append("\(ts) \(line)")
        if log.count > 50 { log.removeFirst(log.count - 50) }
    }
}
