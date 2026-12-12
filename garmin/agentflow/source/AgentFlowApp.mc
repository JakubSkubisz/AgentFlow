// AgentFlow — Phase 1 product app. Screens:
//   1 Home  2 Recording  3 Processing  4 Review  (+ Error)        VoiceViews.mc
//   5 Agent  6 Task status  7 Approval  8 Completed (Preview data) PreviewViews.mc
//   9 Settings (+ Pair)                                            SettingsViews.mc
using Toybox.Application;
using Toybox.WatchUi;

class AgentFlowApp extends Application.AppBase {
    function initialize() {
        AppBase.initialize();
    }

    hidden var _tour = null;

    function onStart(state) {
        Nav.session = new Session();
        if (BuildConfig.TOUR) {
            _tour = new Tour();
            _tour.start();
        }
    }

    function onStop(state) {
        // Recording is foreground-only: leaving the app stops the phone mic too.
        var s = Nav.session;
        if (s != null && (s.state == S_STARTING || s.state == S_RECORDING)) {
            s.mic.cancel();
        }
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
        if (session.isShort()) {
            var v = new ShortSendView(agentName);
            show(v, new ShortSendDelegate(v));
        } else {
            session.ask(agentName);
        }
    }
    function asking() { var v = new AskingView(); show(v, new AskingDelegate(v)); }
    function approve() { var v = new AskApprovalView(); show(v, new AskApprovalDelegate(v)); }
    function answer(text, ok) { show(new AnswerView(text, ok), new AnswerDelegate()); }

    function agents() { var v = new AgentView(); show(v, new AgentDelegate(v)); }
    function task(agentName, resumed) { var v = new TaskView(agentName, resumed); show(v, new TaskDelegate(v)); }
    function approval(agentName) { var v = new ApprovalView(agentName); show(v, new ApprovalDelegate(v)); }
    function done(summary, ok) { var v = new DoneView(summary, ok); show(v, new DoneDelegate(v)); }

    function settings() {
        var m = new SettingsMenu();
        WatchUi.pushView(m, new SettingsDelegate(m), WatchUi.SLIDE_UP);
    }

    function refresh() { WatchUi.requestUpdate(); }
}
