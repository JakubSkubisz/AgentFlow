// Voice-capture state machine. Owns timeouts so no state can wait forever.
// The microphone is pluggable: PhoneMic today (Track B); a native
// Audio.Capture source can implement the same start/stop/cancel later.
using Toybox.Lang;
using Toybox.System;
using Toybox.Timer;

enum {
    S_IDLE,
    S_STARTING,     // asked the mic to start, waiting for confirmation
    S_RECORDING,
    S_PROCESSING,   // stopped, waiting for the transcript
    S_REVIEW,
    S_ERROR,
    S_ASKING,       // Ask Claude / Claude Code: waiting for the answer via the phone
    S_APPROVAL      // Claude Code asks permission; only the user decides (ADR 0009)
}

class Session {
    const START_TIMEOUT_MS = 6000;
    const RESULT_TIMEOUT_MS = 30000;
    const MAX_RECORD_MS = 31000;    // phone caps at 30 s and stops by itself
    const ASK_TIMEOUT_MS = 100000;  // the phone gives up at 90 s and says so
    const CODE_TIMEOUT_MS = 1260000; // Claude Code: the phone gives up at 20 min
    const SHORT_WORDS = 3;          // fewer words than this need an explicit Send before Ask

    var state = S_IDLE;
    var transcript = "";
    var transcriptCleaned = false;   // Phase 2: shown text is the tidied copy (original in Thoughts)
    var route = "";                  // ADR 0021: destination spoken first ("Notion, …"), or ""
    var error = "";
    var recordStartedAt = 0;
    var stoppedAt = 0;
    var lastLatencyMs = -1;
    var waiting = 0;    // captures waiting on the phone for signal
    var askStartedAt = 0;
    var askAgent = "Claude";
    var askStep = "";
    var approvalId = null;
    var approvalText = "";
    var approvalSecs = 120;
    var approvalRisky = false;   // Phase 5: "Are you sure?"
    var approvalAlways = false;  // Phase 5: "Always" offered
    var bgAgent = "";            // ADR 0027: a task left running while the watch shows other screens
    var mic = null;
    hidden var _opened = false;  // ADR 0027: Home has shown once (messages before that are stale)

    hidden var _timer = null;

    function initialize() {
        mic = new PhoneMic(self);
    }

    function micName() {
        return mic.name();
    }

    function start() {
        if (state == S_STARTING || state == S_RECORDING || state == S_PROCESSING) { return; }
        var ready = mic.readyError();
        if (ready != null) {
            fail(ready);
            return;
        }
        transcript = "";
        state = S_STARTING;
        _arm(START_TIMEOUT_MS, method(:onStartTimeout));
        mic.start();
        Nav.recording();
    }

    // Short-recording guard (roadmap #4): fewer than SHORT_WORDS words need an explicit Send.
    function wordCount() {
        var n = 0;
        var inWord = false;
        var cs = transcript.toCharArray();
        for (var i = 0; i < cs.size(); i++) {
            var c = cs[i];
            if (c == ' ' || c == '\n' || c == '\t') {
                inWord = false;
            } else if (!inWord) {
                n += 1;
                inWord = true;
            }
        }
        return n;
    }

    function isShort() {
        return wordCount() < SHORT_WORDS;
    }

    function stop() {
        if (state == S_STARTING) {
            cancel();
            return;
        }
        if (state != S_RECORDING) { return; }
        mic.stop();
        _toProcessing();
    }

    function cancel() {
        _disarm();
        if (state == S_STARTING || state == S_RECORDING) { mic.cancel(); }
        state = S_IDLE;
        Nav.home();
    }

    // Review → Save (the default): the capture is already in Thoughts as a note.
    function save() {
        mic.choose("note");
        state = S_IDLE;
        transcript = "";
        Haptics.play(Haptics.SAVED);
        Nav.saved("Saved", "In Thoughts on your phone");
    }

    // Review → Send to → destination chosen. The phone does the work and the result
    // comes back: Claude (ADR 0008), Claude Code (ADR 0009), Type on Mac, Notion (ADR 0019).
    function ask(agentName) {
        var code = "Claude Code".equals(agentName);
        var mac = "Type on Mac".equals(agentName);    // Phase 2: dictate at the Mac's cursor
        var notion = "Notion".equals(agentName);      // ADR 0019: the phone saves a Notion page
        var reminder = "Reminder".equals(agentName);  // ADR 0026: the phone adds an iPhone reminder
        mic.choose(code ? "claudeCode" : mac ? "mac" : notion ? "notion" : reminder ? "reminder" : "claude");
        askAgent = mac ? "Mac" : reminder ? "Reminders" : agentName;
        askStep = code ? "Starting on your Mac" : mac ? "Typing at your cursor" : notion ? "Saving a page"
                : reminder ? "On your iPhone" : "";
        state = S_ASKING;
        askStartedAt = System.getTimer();
        _arm(code ? CODE_TIMEOUT_MS : ASK_TIMEOUT_MS, method(:onAskTimeout));
        Nav.asking();
    }

    function asking() {
        return state == S_ASKING || state == S_APPROVAL;
    }

    // ADR 0027: Home is showing. Ask the phone what the watch missed. The first time after
    // AgentFlow starts it may also show a task still running.
    function onHome() {
        mic.ping(!_opened);
        _opened = true;
    }

    // ADR 0027: Back on Working leaves the task running. The phone buzzes the watch when it
    // needs an OK or ends, and Home shows it until then.
    function leaveAsk() {
        if (state != S_ASKING) { return; }
        _disarm();
        bgAgent = askAgent;
        state = S_IDLE;
        transcript = "";
        Nav.home();
    }

    // Home → Down while a task runs: its Working screen again (the phone sends the latest step).
    function resumeAsk() {
        if (bgAgent.length() == 0 || state != S_IDLE) { return; }
        askAgent = bgAgent;
        bgAgent = "";
        state = S_ASKING;
        _arm("Claude Code".equals(askAgent) ? CODE_TIMEOUT_MS : ASK_TIMEOUT_MS, method(:onAskTimeout));
        mic.ping(true);
        Nav.asking();
    }

    // ADR 0027: AgentFlow opened (or Home → Down) while a task runs: show its Working screen.
    function onWorking(agent, step, secs) as Void {
        if (!_opened) { return; }
        if (state == S_ASKING) {
            askStep = step;
            askStartedAt = System.getTimer() - secs * 1000;
            Nav.refresh();
            return;
        }
        if (state != S_IDLE && state != S_ERROR) { return; }
        if (agent != null) { askAgent = agent; }
        askStep = step;
        askStartedAt = System.getTimer() - secs * 1000;
        bgAgent = "";
        state = S_ASKING;
        _arm("Claude Code".equals(askAgent) ? CODE_TIMEOUT_MS : ASK_TIMEOUT_MS, method(:onAskTimeout));
        Nav.asking();
    }

    // ADR 0027: the phone has no task running and nothing the watch missed. A Working screen
    // left from a task that ended unseen (e.g. stopped on the Mac) goes home.
    function onIdle() as Void {
        if (!_opened) { return; }
        bgAgent = "";
        if (state == S_ASKING) {
            _disarm();
            state = S_IDLE;
            Nav.home();
        } else {
            Nav.refresh();
        }
    }

    // ADR 0027: results and approvals may arrive while Home or an error shows (a task left
    // running), but never over a recording or Review: the phone sends them again at Home.
    hidden function _canInterrupt() {
        return _opened && (asking() || state == S_IDLE || state == S_ERROR);
    }

    function cancelAsk() {
        if (!asking()) { return; }
        bgAgent = "";
        mic.cancelAsk();
        discard();
    }

    function onStep(text) as Void {
        if (!asking()) { return; }
        askStep = text;
        Nav.refresh();
    }

    // Claude Code wants to run something. Show it until the user answers.
    function onApproval(id, text, secs, risky, always) as Void {
        if (state == S_APPROVAL && id.equals(approvalId)) { return; }    // sent again: already showing
        if (!_canInterrupt()) { return; }
        if (!asking()) {                       // ADR 0027: from Home (a task left running) or a reopen
            askAgent = "Claude Code";
            askStartedAt = System.getTimer();
            _arm(CODE_TIMEOUT_MS, method(:onAskTimeout));
        }
        bgAgent = "";
        approvalId = id;
        approvalText = text;
        approvalSecs = secs;
        approvalRisky = risky;
        approvalAlways = always;
        state = S_APPROVAL;
        Nav.approve();
    }

    // choice: 0 deny, 1 allow once, 2 always allow (Phase 5); sure: "Are you sure?" answered Yes
    function decide(choice, sure) {
        if (state != S_APPROVAL || approvalId == null) { return; }
        mic.decide(approvalId, choice, sure);
        approvalId = null;
        state = S_ASKING;
        askStep = choice == 2 ? "Always allowed. Continuing" : choice == 1 ? "Allowed. Continuing" : "Denied. Stopping";
        Nav.asking();
    }

    function onAnswer(text, agent) as Void {
        if (!_canInterrupt()) { return; }
        if (agent != null) { askAgent = agent; }
        _finishAsk(text, true);
    }

    function onAskError(text, agent) as Void {
        if (!_canInterrupt()) { return; }
        if (agent != null) { askAgent = agent; }
        _finishAsk(text, false);
    }

    function onAskTimeout() as Void {
        if (asking()) { _finishAsk("No answer yet. Check Thoughts on your phone.", false); }
    }

    hidden function _finishAsk(text, ok) {
        _disarm();
        bgAgent = "";
        state = S_IDLE;
        transcript = "";
        Nav.answer(text, ok);
    }

    function askElapsedMs() {
        return asking() ? System.getTimer() - askStartedAt : 0;
    }

    // Review → Redo: drop this capture and record again.
    function redo() {
        mic.redo();
        state = S_IDLE;
        start();
    }

    function discard() {
        _disarm();
        state = S_IDLE;
        transcript = "";
        Nav.home();
    }

    function fail(msg) {
        _disarm();
        if (state == S_STARTING || state == S_RECORDING) { mic.cancel(); }
        state = S_ERROR;
        error = msg;
        Haptics.play(Haptics.ERROR);
        Nav.error();
    }

    // --- mic callbacks ---

    function onMicStarted() as Void {
        if (state != S_STARTING) { return; }
        state = S_RECORDING;
        recordStartedAt = System.getTimer();
        _arm(MAX_RECORD_MS, method(:onRecordCap));
        Haptics.play(Haptics.LISTENING);
        Nav.refresh();
    }

    // The mic stopped by itself (e.g. phone's 30 s cap).
    function onMicStopped() as Void {
        if (state == S_RECORDING) { _toProcessing(); }
    }

    function onTranscript(text) as Void {
        if (state != S_PROCESSING && state != S_RECORDING) { return; }
        _disarm();
        lastLatencyMs = stoppedAt > 0 ? System.getTimer() - stoppedAt : -1;
        if (text == null || text.length() == 0) {
            fail("Didn't catch that. Try again.");
            return;
        }
        transcript = text;
        state = S_REVIEW;
        Haptics.play(Haptics.READY);
        Nav.review();
    }

    // No signal: the phone keeps the capture and sends it later.
    function onQueued() as Void {
        if (state != S_PROCESSING && state != S_RECORDING) { return; }
        _disarm();
        state = S_IDLE;
        transcript = "";
        Haptics.play(Haptics.SAVED);
        Nav.saved("Saved for later", "No signal. Sends when your phone is online.");
    }

    function onWaiting(n) as Void {
        waiting = n;
        Nav.refresh();
    }

    function onMicError(msg) as Void {
        if (state == S_IDLE || state == S_REVIEW || state == S_ERROR) { return; }
        fail(msg);
    }

    // --- timeouts ---

    function onStartTimeout() as Void {
        if (state == S_STARTING) { fail("Phone didn't respond. Open the iPhone app."); }
    }

    function onRecordCap() as Void {
        if (state == S_RECORDING) { stop(); }
    }

    function onResultTimeout() as Void {
        if (state == S_PROCESSING) { fail("No transcript. Check your phone."); }
    }

    function elapsedMs() {
        return state == S_RECORDING ? System.getTimer() - recordStartedAt : 0;
    }

    hidden function _toProcessing() {
        state = S_PROCESSING;
        stoppedAt = System.getTimer();
        _arm(RESULT_TIMEOUT_MS, method(:onResultTimeout));
        Nav.processing();
    }

    hidden function _arm(ms, cb) {
        _disarm();
        _timer = new Timer.Timer();
        _timer.start(cb, ms, false);
    }

    hidden function _disarm() {
        if (_timer != null) {
            _timer.stop();
            _timer = null;
        }
    }
}
