// Simulator-only demo tour: plays three use cases with sample data and natural
// timing, for the demo video (scripts/demo-video/) and visual review. Compiled
// in always, but runs only when BuildConfig.TOUR is true
// (AGENTFLOW_TOUR=1 scripts/build-watch.sh ...). Never sideload a tour build.
// Nothing is sent to the phone: the tour drives the screens directly.
//
// Scenes: 1 save a thought (steps 1-5) · 2 Ask Claude Code, preview (6-16)
//         3 no signal, saved for later (17-22).
// HOLD[i] is the time from step i to step i+1 (step 0 = Home at app start).
// scripts/demo-video/compose.swift mirrors these numbers.
using Toybox.System;
using Toybox.Timer;
using Toybox.WatchUi;

class Tour {
    const HOLD = [3000, 800, 5500, 1700, 3500, 3500,
                  800, 4500, 1600, 3000, 1500, 1300, 5300, 3000, 1500, 7000, 2000,
                  800, 4000, 1200, 3000, 4000, 3000];
    hidden var _i = 0;
    hidden var _timer;
    hidden var _agents;
    hidden var _approval;

    function start() {
        _timer = new Timer.Timer();
        System.println("TOUR 0");
        _timer.start(method(:step), HOLD[0], false);
    }

    function step() as Void {
        var s = Nav.session;
        var now = System.getTimer();
        _i += 1;
        System.println("TOUR " + _i);
        if (_i == 1 || _i == 6 || _i == 17) {            // press START
            s.state = S_STARTING;
            Nav.recording();
        } else if (_i == 2 || _i == 7 || _i == 18) {     // phone mic is live
            s.state = S_RECORDING;
            s.recordStartedAt = now;
            Haptics.play(Haptics.LISTENING);
            WatchUi.requestUpdate();
        } else if (_i == 3 || _i == 8 || _i == 19) {     // press START to stop
            s.state = S_PROCESSING;
            s.stoppedAt = now;
            Nav.processing();
        } else if (_i == 4) {                            // transcript back
            s.state = S_REVIEW;
            s.transcript = "Pick up oat milk and book the dentist for Friday.";
            Haptics.play(Haptics.READY);
            Nav.review();
        } else if (_i == 5) {                            // START = Save
            s.state = S_IDLE;
            Haptics.play(Haptics.SAVED);
            Nav.saved("Saved", "In Thoughts on your phone");   // goes Home by itself
        } else if (_i == 9) {
            s.state = S_REVIEW;
            s.transcript = "Run the tests and fix the failing login check.";
            Haptics.play(Haptics.READY);
            Nav.review();
        } else if (_i == 10) {                           // UP = Ask
            _agents = new AgentView();
            Nav.show(_agents, new AgentDelegate(_agents));
        } else if (_i == 11) {                           // DOWN to Claude Code
            _agents.sel = 1;
            WatchUi.requestUpdate();
        } else if (_i == 12) {                           // START: sample task runs
            s.state = S_IDLE;
            Nav.task("Claude Code", false);              // asks for approval at 5 s
        } else if (_i == 13) {                           // take over that approval screen
            _approval = new ApprovalView("Claude Code");
            Nav.show(_approval, new ApprovalDelegate(_approval));
        } else if (_i == 14 || _i == 15) {               // START twice: arm, then confirm
            _approval.allow();
        } else if (_i == 16) {
            Nav.home();
        } else if (_i == 20) {                           // no signal: kept on the phone
            s.state = S_IDLE;
            s.waiting = 1;
            Haptics.play(Haptics.SAVED);
            Nav.saved("Saved for later", "No signal. Sends when your phone is online.");
        } else if (_i == 22) {                           // back online: sent
            s.waiting = 0;
            WatchUi.requestUpdate();
        }
        if (_i < HOLD.size()) {
            _timer.start(method(:step), HOLD[_i], false);
        } else {
            System.println("TOUR END");
        }
    }
}
