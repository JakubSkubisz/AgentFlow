// Simulator-only screen tour for visual review: steps through every screen
// with sample data. Compiled in always, but runs only when
// BuildConfig.TOUR is true (AGENTFLOW_TOUR=1 scripts/build-watch.sh ...).
using Toybox.System;
using Toybox.Timer;
using Toybox.WatchUi;

class Tour {
    const STEP_MS = 3000;
    hidden var _i = 0;
    hidden var _timer;

    function start() {
        _timer = new Timer.Timer();
        _timer.start(method(:step), STEP_MS, true);
    }

    function step() as Void {
        var s = Nav.session;
        var now = System.getTimer();
        _i += 1;
        if (_i == 1) { return; }   // hold on Home one more step
        if (_i == 2) { s.state = S_STARTING; Nav.recording(); }
        else if (_i == 3) { s.state = S_RECORDING; s.recordStartedAt = now - 7000; Nav.recording(); }
        else if (_i == 4) { s.state = S_PROCESSING; s.stoppedAt = now - 400; Nav.processing(); }
        else if (_i == 5) { s.state = S_REVIEW; s.transcript = "Create a reminder to buy milk tomorrow morning."; Nav.review(); }
        else if (_i == 6) { Nav.agents(); }
        else if (_i == 7) { Nav.task("Claude Code", false); }
        else if (_i == 8) { Nav.approval("Claude Code"); }
        else if (_i == 9) { Nav.done("Tests pass · 12 files", true); }
        else if (_i == 10) { s.state = S_ERROR; s.error = "Phone didn't respond. Open the iPhone app."; Nav.error(); }
        else if (_i == 11) { s.state = S_IDLE; Nav.home(); Nav.settings(); }
        else { _timer.stop(); }
    }
}
