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
    const HOLD_MS = 600;            // START held longer than this = hold-to-talk: letting go stops
    const SHORT_WORDS = 3;          // fewer words than this need an explicit Send before Ask

    var state = S_IDLE;
    var transcript = "";
    var transcriptCleaned = false;   // Phase 2: shown text is the tidied copy (original in Thoughts)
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
    var mic = null;
    var holdDown = false;      // START is still held since it started this recording
    var pressAt = 0;

    hidden var _timer = null;
    hidden var _quietUntil = 0;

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
        holdDown = false;
        transcript = "";
        state = S_STARTING;
        _arm(START_TIMEOUT_MS, method(:onStartTimeout));
        mic.start();
        Nav.recording();
    }

    // START pressed down on Home. A quick press then works as before (press again to
    // stop); holding it past HOLD_MS makes letting go stop the recording.
    function pressStart() {
        start();
        holdDown = true;
        pressAt = System.getTimer();
    }

    // START let go, on whichever voice screen is showing. Returns true if it was handled.
    function releaseStart() {
        if (!holdDown) { return false; }
        holdDown = false;
        var now = System.getTimer();
        _quietUntil = now + 400;      // the same press must not also count as a select
        if (now - pressAt >= HOLD_MS) {
            if (state == S_RECORDING) {
                stop();
            } else if (state == S_STARTING) {
                fail("Keep holding until it buzzes, then talk.");
            }
        }
        return true;
    }

    // Hold-to-talk is on: the user is still holding START.
    function holding() {
        return holdDown && System.getTimer() - pressAt >= HOLD_MS;
    }

    // Select events from the press that started the recording are ignored.
    function selectIgnored() {
        var now = System.getTimer();
        if (holdDown && now - pressAt > MAX_RECORD_MS + 5000) { holdDown = false; }  // a lost release never locks START
        return holdDown || now < _quietUntil;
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

    // Review → Ask → agent chosen. Claude is real (Phase 3, ADR 0008): the phone sends
    // the transcript and the answer comes back. Claude Code stays a preview until Phase 4.
    function ask(agentName) {
        var code = "Claude Code".equals(agentName);
        var mac = "Type on Mac".equals(agentName);    // Phase 2: dictate at the Mac's cursor
        mic.choose(code ? "claudeCode" : mac ? "mac" : "claude");
        askAgent = mac ? "Mac" : agentName;
        askStep = code ? "Starting on your Mac" : mac ? "Typing at your cursor" : "";
        state = S_ASKING;
        askStartedAt = System.getTimer();
        _arm(code ? CODE_TIMEOUT_MS : ASK_TIMEOUT_MS, method(:onAskTimeout));
        Nav.asking();
    }

    function asking() {
        return state == S_ASKING || state == S_APPROVAL;
    }

    function cancelAsk() {
        if (!asking()) { return; }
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
        if (!asking()) { return; }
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

    function onAnswer(text) as Void {
        if (!asking()) { return; }
        _finishAsk(text, true);
    }

    function onAskError(text) as Void {
        if (!asking()) { return; }
        _finishAsk(text, false);
    }

    function onAskTimeout() as Void {
        if (asking()) { _finishAsk("No answer yet. Check Thoughts on your phone.", false); }
    }

    hidden function _finishAsk(text, ok) {
        _disarm();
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
