// Simulator-only layout gallery: shows every screen in turn with the longest realistic
// text, so scripts/watch-gallery.sh can screenshot each one on every device size.
// Runs only when BuildConfig.GALLERY is true (AGENTFLOW_GALLERY=1). Never sideload it.
// Nothing is sent to the phone: it sets the session's fields and shows views directly.
using Toybox.System;
using Toybox.Timer;
using Toybox.WatchUi;

class Gallery {
    const STEP_MS = 1800;
    const LONG = "Remind me to call the dentist on Friday morning, pick up oat milk and eggs, and ask Sam whether the tempo run is still on for Saturday at eight.";
    hidden var _i = 0;
    hidden var _timer;

    function start() {
        _timer = new Timer.Timer();
        _timer.start(method(:step), 2500, false);
    }

    hidden function _show(name, v, d) {
        System.println("GALLERY " + _i + " " + name);
        Nav.show(v, d);
    }

    function step() as Void {
        var s = Nav.session;
        var now = System.getTimer();
        _i += 1;
        if (_i == 1) {
            s.waiting = 2;
            var v = new HomeView(); _show("home-waiting", v, new HomeDelegate(v));
        } else if (_i == 2) {
            s.waiting = 0; s.state = S_STARTING;
            _show("recording-starting", new RecordingView(), new RecordingDelegate());
        } else if (_i == 3) {
            s.state = S_RECORDING; s.recordStartedAt = now - 23000;
            _show("recording", new RecordingView(), new RecordingDelegate());
        } else if (_i == 4) {
            s.state = S_PROCESSING; s.stoppedAt = now - 2400;
            _show("processing", new ProcessingView(), new ProcessingDelegate());
        } else if (_i == 5) {
            s.state = S_REVIEW; s.transcript = LONG; s.transcriptCleaned = true; s.route = "";
            var v = new ReviewView(); _show("review-long", v, new ReviewDelegate(v));
        } else if (_i == 6) {
            s.transcript = "Fix the failing login test and run the whole suite again."; s.route = "Claude Code";
            var v = new ReviewView(); _show("review-routed", v, new ReviewDelegate(v));
        } else if (_i == 7) {
            s.transcript = "Okay"; s.route = ""; s.transcriptCleaned = false;
            var v = new ReviewView(); _show("review-short", v, new ReviewDelegate(v));
        } else if (_i == 8) {
            var v = new AgentView(); v.sel = 3; _show("agents", v, new AgentDelegate(v));
        } else if (_i == 9) {
            var v = new ShortSendView("Type on Mac"); _show("short-send", v, new ShortSendDelegate(v));
        } else if (_i == 10) {
            s.state = S_ASKING; s.askAgent = "Claude Code"; s.askStartedAt = now - 75000;
            s.askStep = "Running npm test in sandbox/app/frontend";
            var v = new AskingView(); _show("asking", v, new AskingDelegate(v));
        } else if (_i == 11) {
            s.state = S_APPROVAL; s.approvalSecs = 120; s.approvalRisky = false; s.approvalAlways = true;
            s.approvalText = "Run: npx playwright test tests/login.spec.ts --project=chromium --reporter=line --workers=2";
            var v = new AskApprovalView(); _show("approval-always", v, new AskApprovalDelegate(v));
        } else if (_i == 12) {
            s.approvalRisky = true; s.approvalAlways = false;
            // The longest text the phone sends (120 characters, the real command since review F2).
            s.approvalText = "Run: cd app/frontend && npm ci && npx playwright test test … workers=2 --retries=0 --timeout=60000 ; rm -rf ~/Documents";
            var v = new AskApprovalView(); _show("approval-risky", v, new AskApprovalDelegate(v));
        } else if (_i == 13) {
            var v = new AskApprovalView(); v.step = 2; _show("approval-sure", v, new AskApprovalDelegate(v));
        } else if (_i == 14) {
            s.state = S_IDLE; s.askAgent = "Claude";
            _show("answer-long", new AnswerView(LONG, true), new AnswerDelegate());
        } else if (_i == 15) {
            s.askAgent = "Claude Code";
            _show("answer-failed", new AnswerView("Your Mac isn't connected. Open AgentFlow on the Mac and try again.", false), new AnswerDelegate());
        } else if (_i == 16) {
            _show("saved-later", new SavedView("Saved for later", "No signal. Sends when your phone is online."), new SavedDelegate());
        } else if (_i == 17) {
            s.error = "Phone didn't respond. Open the iPhone app and check Bluetooth.";
            var v = new ErrorView(); _show("error", v, new ErrorDelegate(v));
        } else if (_i == 18) {
            // ADR 0026: a spoken reminder, as the phone sends it (title, then when).
            s.state = S_REVIEW; s.transcript = "Call the dentist about moving Friday's cleaning\ntomorrow 10:00 AM";
            s.route = "Reminder"; s.transcriptCleaned = false;
            var v = new ReviewView(); _show("review-reminder", v, new ReviewDelegate(v));
        } else if (_i == 19) {
            s.state = S_ASKING; s.askAgent = "Reminders"; s.askStep = "On your iPhone"; s.askStartedAt = now - 1200;
            var v = new AskingView(); _show("asking-reminder", v, new AskingDelegate(v));
        } else if (_i == 20) {
            s.state = S_IDLE;
            _show("answer-reminder", new AnswerView("Set for tomorrow\n10:00 AM", true), new AnswerDelegate());
        } else if (_i == 21) {
            // ADR 0027: a task left running, seen from Home; then the Stop confirm.
            s.state = S_IDLE; s.bgAgent = "Claude Code";
            var v = new HomeView(); _show("home-working", v, new HomeDelegate(v));
        } else if (_i == 22) {
            s.bgAgent = ""; s.state = S_ASKING; s.askAgent = "Claude Code"; s.askStep = "Starting in sandbox";
            s.askStartedAt = now - 75000;
            var v = new AskingView(); _show("asking-code", v, new AskingDelegate(v));
        } else if (_i == 23) {
            _show("stop-ask", new StopAskView(), new StopAskDelegate());
        } else if (_i == 24) {
            s.state = S_REVIEW; s.transcript = "Fix the failing login test and run the whole suite again.\nin sandbox";
            s.route = "Claude Code"; s.transcriptCleaned = false;
            var v = new ReviewView(); _show("review-code-folder", v, new ReviewDelegate(v));
        } else if (_i == 25) {
            System.println("GALLERY " + _i + " settings");
            Nav.settings();
        } else {
            System.println("GALLERY END");
            return;
        }
        _timer.start(method(:step), STEP_MS, false);
    }
}
