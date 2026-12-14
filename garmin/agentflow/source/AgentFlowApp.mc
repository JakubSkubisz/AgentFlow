// AgentFlow watch app. Screens:
//   Home, Recording, Transcribing, Review, Saved, Error, Short check   VoiceViews.mc
//   Send to, Working, Claude Code approval, Answer                     AskViews.mc
//   Settings, Test buzzes, Watch pairing                               SettingsViews.mc
// Logic: Session.mc (state machine), PhoneMic.mc (phone link). Look: Theme.mc, Haptics.mc.
// Simulator only: Tour.mc (first demo video), AdTour.mc (the day-in-the-life ad),
// Gallery.mc (layout check).
using Toybox.Application;
using Toybox.WatchUi;

class AgentFlowApp extends Application.AppBase {
    function initialize() {
        AppBase.initialize();
    }

    hidden var _tour = null;
    hidden var _gallery = null;
    hidden var _ad = null;

    function onStart(state) {
        Nav.session = new Session();
        if (BuildConfig.TOUR) {
            _tour = new Tour();
            _tour.start();
        } else if (BuildConfig.AD) {
            _ad = new AdTour();
            _ad.start();
        } else if (BuildConfig.GALLERY) {
            _gallery = new Gallery();
            _gallery.start();
        }
    }

    function onStop(state) {
        // Recording is foreground-only: leaving the app stops the phone mic too.
        var s = Nav.session;
        if (s != null && (s.state == S_STARTING || s.state == S_RECORDING)) {
            s.mic.cancel();
        }
        // ADR 0027: a task keeps running on the Mac. The phone now buzzes the watch and asks it
        // to reopen AgentFlow when it needs an OK or ends.
        if (s != null) { s.mic.away(); }
    }

    function getInitialView() {
        var v = new HomeView();
        return [v, new HomeDelegate(v)];
    }
}

// Screen switching for the main flow. switchToView keeps the stack shallow;
// only Settings and Pair are pushed on top of Home.
module Nav {
    var session = null;

    function show(view, delegate) {
        WatchUi.switchToView(view, delegate, WatchUi.SLIDE_IMMEDIATE);
    }

    function home() { var v = new HomeView(); show(v, new HomeDelegate(v)); }
    function recording() { show(new RecordingView(), new RecordingDelegate()); }
    function processing() { show(new ProcessingView(), new ProcessingDelegate()); }
    function review() { var v = new ReviewView(); show(v, new ReviewDelegate(v)); }
    function error() { var v = new ErrorView(); show(v, new ErrorDelegate(v)); }
    function saved(title, sub) { show(new SavedView(title, sub), new SavedDelegate()); }
    function ask(agentName) {
        if (session.isShort() && !"Reminder".equals(agentName)) {
            var v = new ShortSendView(agentName);
            show(v, new ShortSendDelegate(v));
        } else {
            session.ask(agentName);
        }
    }
    function asking() { var v = new AskingView(); show(v, new AskingDelegate(v)); }
    function stopAsk() { show(new StopAskView(), new StopAskDelegate()); }
    function approve() { var v = new AskApprovalView(); show(v, new AskApprovalDelegate(v)); }
    function answer(text, ok) { show(new AnswerView(text, ok), new AnswerDelegate()); }

    function agents() { var v = new AgentView(); show(v, new AgentDelegate(v)); }

    function settings() {
        var m = new SettingsMenu();
        WatchUi.pushView(m, new SettingsDelegate(m), WatchUi.SLIDE_UP);
    }

    function refresh() { WatchUi.requestUpdate(); }
}
