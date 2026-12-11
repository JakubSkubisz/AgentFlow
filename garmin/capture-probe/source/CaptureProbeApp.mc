// AgentFlow Capture Probe — Phase 0 test tool for watches WITH Audio.Capture.
// SELECT / tap: start-stop recording.  MENU: pair, format matrix, clear.
using Toybox.Application;
using Toybox.Graphics;
using Toybox.WatchUi;

class CaptureProbeApp extends Application.AppBase {
    var pairing;
    var recorder;

    function initialize() {
        AppBase.initialize();
    }

    function onStart(state) {
        pairing = new Pairing();
        recorder = new Recorder();
        Log.add(recorder.supported() ? "mic API available" : "NO Audio.Capture");
        Log.add(Api.isPaired() ? "paired" : "not paired");
    }

    function onStop(state) {
        if (pairing != null) { pairing.stop(); }
        if (recorder != null) { recorder.abort(); }
    }

    function getInitialView() {
        return [new RecordView(self), new CaptureDelegate(self)];
    }
}

class RecordView extends LogView {
    hidden var _app;

    function initialize(app) {
        LogView.initialize("AgentFlow Capture");
        _app = app;
    }

    function onUpdate(dc) {
        LogView.onUpdate(dc);
        var r = _app.recorder;
        if (r != null && r.state == :recording) {
            var w = dc.getWidth();
            var h = dc.getHeight();
            dc.setColor(0xE53935, Graphics.COLOR_TRANSPARENT);
            dc.fillCircle(w / 2, h / 2, w / 6);
            dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
            var t = r.elapsed;
            dc.drawText(w / 2, h / 2, Graphics.FONT_MEDIUM, (t / 60) + ":" + (t % 60).format("%02d"),
                Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        }
    }
}

class CaptureDelegate extends WatchUi.BehaviorDelegate {
    hidden var _app;

    function initialize(app) {
        BehaviorDelegate.initialize();
        _app = app;
    }

    function onSelect() {
        _app.recorder.toggle();
        return true;
    }

    function onMenu() {
        var m = new WatchUi.Menu2({ :title => "Probe" });
        m.addItem(new WatchUi.MenuItem("Pair", null, :pair, {}));
        m.addItem(new WatchUi.MenuItem("Format matrix", null, :matrix, {}));
        m.addItem(new WatchUi.MenuItem("Clear log", null, :clear, {}));
        WatchUi.pushView(m, new CaptureMenuDelegate(_app), WatchUi.SLIDE_UP);
        return true;
    }
}

class CaptureMenuDelegate extends WatchUi.Menu2InputDelegate {
    hidden var _app;

    function initialize(app) {
        Menu2InputDelegate.initialize();
        _app = app;
    }

    function onSelect(item) {
        var id = item.getId();
        WatchUi.popView(WatchUi.SLIDE_DOWN);
        if (id == :pair) { _app.pairing.start(); }
        else if (id == :matrix) { new FormatMatrix().run(); }
        else if (id == :clear) { Log.clear(); }
    }
}
