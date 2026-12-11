// AgentFlow Remote Probe — Phase 0 test tool for watches WITHOUT Audio.Capture
// (validated target: Forerunner 265). Not the product UI.
using Toybox.Application;
using Toybox.Lang;
using Toybox.WatchUi;

class RemoteProbeApp extends Application.AppBase {
    var pairing;
    var link;
    var bench;

    function initialize() {
        AppBase.initialize();
    }

    function onStart(state) {
        pairing = new Pairing();
        link = new PhoneLink();
        Log.add(Api.isPaired() ? "paired" : "not paired");
        Log.add("SELECT/tap = PTT, MENU = tests");
    }

    function onStop(state) {
        if (pairing != null) { pairing.stop(); }
    }

    function getInitialView() {
        return [new LogView("AgentFlow Remote"), new RemoteDelegate(self)];
    }

    function onSettingsChanged() {
        Log.add("settings updated");
    }
}

class RemoteDelegate extends WatchUi.BehaviorDelegate {
    hidden var _app;

    function initialize(app) {
        BehaviorDelegate.initialize();
        _app = app;
    }

    function onSelect() {
        _app.link.toggle();
        return true;
    }

    function onMenu() {
        var m = new WatchUi.Menu2({ :title => "Probe" });
        m.addItem(new WatchUi.MenuItem("Pair", null, :pair, {}));
        m.addItem(new WatchUi.MenuItem("Bench raw", "ByteArray body", :benchRaw, {}));
        m.addItem(new WatchUi.MenuItem("Bench b64", "JSON base64", :benchB64, {}));
        m.addItem(new WatchUi.MenuItem("Ping phone", null, :ping, {}));
        m.addItem(new WatchUi.MenuItem("Clear log", null, :clear, {}));
        WatchUi.pushView(m, new RemoteMenuDelegate(_app), WatchUi.SLIDE_UP);
        return true;
    }
}

class RemoteMenuDelegate extends WatchUi.Menu2InputDelegate {
    hidden var _app;

    function initialize(app) {
        Menu2InputDelegate.initialize();
        _app = app;
    }

    function onSelect(item) {
        var id = item.getId();
        WatchUi.popView(WatchUi.SLIDE_DOWN);
        if (id == :pair) {
            _app.pairing.start();
        } else if (id == :benchRaw || id == :benchB64) {
            if (_app.bench != null && _app.bench.running) { Log.add("bench busy"); return; }
            _app.bench = new Benchmark(id == :benchRaw ? "raw" : "b64");
            _app.bench.start();
        } else if (id == :ping) {
            _app.link.ping();
        } else if (id == :clear) {
            Log.clear();
        }
    }
}
