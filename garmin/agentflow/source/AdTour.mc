// Simulator-only script for the "day with AgentFlow" ad (scripts/ad-video/). Runs only
// when BuildConfig.AD is true (AGENTFLOW_AD=1 scripts/build-watch.sh ...). Never sideload it.
// Nothing is sent to the phone: it sets the session's fields and shows the real screens
// with sample data. Prints "AD n" at each step; scripts/ad-video/compose.swift keys off them.
//
// Scenes: 1 Notion by voice (steps 1-7) · 2 Ask Claude (8-14) · 3 Claude Code with an
//         approval (15-25) · 4 Type on your Mac (26-32).
using Toybox.System;
using Toybox.Timer;
using Toybox.WatchUi;

class AdTour {
    // HOLD[i]: ms from step i to step i+1 (step 0 = Home at app start).
    const HOLD = [2500,
                  600, 3400, 1200, 2400, 1300, 2800, 1000,           // 1-7   Notion
                  600, 2800, 1200, 2200, 2000, 3600, 1000,           // 8-14  Claude
                  600, 2600, 1200, 2200, 1800, 1800, 2200, 1100, 2200, 3200, 1000,   // 15-25 Claude Code
                  600, 3000, 1200, 2200, 1600, 2800, 800];           // 26-32 Mac
    hidden var _i = 0;
    hidden var _timer;
    hidden var _approval;

    function start() {
        _timer = new Timer.Timer();
        System.println("AD 0");
        _timer.start(method(:step), HOLD[0], false);
    }

    // One voice capture: START, the phone mic goes live, START again, transcript with a
    // spoken destination, START sends.
    hidden function capture(k, route, text, agent, stepText) {
        var s = Nav.session;
        var now = System.getTimer();
        if (k == 0) {
            s.state = S_STARTING;
            Nav.recording();
        } else if (k == 1) {
            s.state = S_RECORDING;
            s.recordStartedAt = now;
            Haptics.play(Haptics.LISTENING);
            WatchUi.requestUpdate();
        } else if (k == 2) {
            s.state = S_PROCESSING;
            s.stoppedAt = now;
            Nav.processing();
        } else if (k == 3) {
            s.state = S_REVIEW;
            s.transcript = text;
            s.transcriptCleaned = true;
            s.route = route;
            Haptics.play(Haptics.READY);
            Nav.review();
        } else if (k == 4) {
            s.state = S_ASKING;
            s.askAgent = agent;
            s.askStep = stepText;
            s.askStartedAt = now;
            Nav.asking();
        }
    }

    hidden function answer(text) {
        var s = Nav.session;
        s.state = S_IDLE;
        s.route = "";
        Nav.answer(text, true);
    }

    function step() as Void {
        var s = Nav.session;
        _i += 1;
        System.println("AD " + _i);
        var i = _i;
        if (i >= 1 && i <= 5) {
            capture(i - 1, "Notion", "Offsite idea: a sunrise trail run, then breakfast together at the lake.", "Notion", "Saving a page");
        } else if (i == 6) {
            answer("Saved to Notion");
        } else if (i == 7 || i == 14 || i == 25 || i == 32) {
            s.state = S_IDLE;
            Nav.home();
        } else if (i >= 8 && i <= 12) {
            capture(i - 8, "Claude", "What should I eat after a tempo run?", "Claude", "");
        } else if (i == 13) {
            answer("Carbs + protein within an hour: yogurt, fruit and granola. And water.");
        } else if (i >= 15 && i <= 19) {
            capture(i - 15, "Claude Code", "Fix the failing login test.", "Claude Code", "Reading the login code");
        } else if (i == 20) {
            s.askStep = "Found it: expiry check is off by one";
            WatchUi.requestUpdate();
        } else if (i == 21) {
            s.state = S_APPROVAL;
            s.approvalText = "Run: npm test";
            s.approvalSecs = 120;
            s.approvalRisky = false;
            s.approvalAlways = false;
            _approval = new AskApprovalView();
            Nav.show(_approval, new AskApprovalDelegate(_approval));
        } else if (i == 22) {
            _approval.allow();                       // first press: armed
        } else if (i == 23) {                        // second press: shown, not sent
            s.state = S_ASKING;
            s.askStep = "Allowed. Running tests";
            Nav.asking();
        } else if (i == 24) {
            answer("Tests pass. Login fixed in 2 files.");
        } else if (i >= 26 && i <= 30) {
            capture(i - 26, "Type on Mac", "Hi Sam, running ten minutes late. Start without me.", "Mac", "Typing at your cursor");
        } else if (i == 31) {
            answer("Typed on your Mac");
        }
        if (_i < HOLD.size()) {
            _timer.start(method(:step), HOLD[_i], false);
        } else {
            System.println("AD END");
        }
    }
}
