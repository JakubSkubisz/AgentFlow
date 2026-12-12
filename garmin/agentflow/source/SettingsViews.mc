// Screen 9: settings and connection status (native Menu2: buttons, swipe and
// tap all work), plus the watch-pairing screen.
using Toybox.Communications;
using Toybox.Graphics as Gfx;
using Toybox.Lang;
using Toybox.System;
using Toybox.Timer;
using Toybox.WatchUi;

class SettingsMenu extends WatchUi.Menu2 {
    var phoneItem;
    var serverItem;
    var pairItem;
    hidden var _sentAt = 0;

    function initialize() {
        Menu2.initialize({ :title => "Settings" });
        phoneItem = new WatchUi.MenuItem("Phone", _phoneText(), :phone, {});
        serverItem = new WatchUi.MenuItem("Server", "Checking…", :server, {});
        pairItem = new WatchUi.MenuItem("Watch pairing", Api.isPaired() ? "Paired" : "Not paired", :pair, {});
        addItem(phoneItem);
        addItem(serverItem);
        addItem(pairItem);
        addItem(new WatchUi.MenuItem("Microphone", Nav.session.micName() + " · armed in phone app", :mic, {}));
        addItem(new WatchUi.MenuItem("Test buzzes", "Feel each alert", :buzzes, {}));
        addItem(new WatchUi.MenuItem("AgentFlow", "v0.2 · 12 Dec · Save/Ask", :about, {}));
        checkServer();
    }

    hidden function _phoneText() {
        return System.getDeviceSettings().phoneConnected ? "Connected" : "Not connected";
    }

    function refreshPhone() {
        phoneItem.setSubLabel(_phoneText());
        pairItem.setSubLabel(Api.isPaired() ? "Paired" : "Not paired");
        WatchUi.requestUpdate();
    }

    function checkServer() {
        if (Api.baseUrl().length() == 0) {
            serverItem.setSubLabel("No server URL set");
            return;
        }
        serverItem.setSubLabel("Checking…");
        _sentAt = System.getTimer();
        Communications.makeWebRequest(
            Api.baseUrl() + "/healthz",
            null,
            {
                :method => Communications.HTTP_REQUEST_METHOD_GET,
                :responseType => Communications.HTTP_RESPONSE_CONTENT_TYPE_JSON
            },
            method(:onHealth)
        );
    }

    function onHealth(code as Lang.Number, data as Communications.ContentType or Null) as Void {
        if (code == 200) {
            serverItem.setSubLabel("Online · " + (System.getTimer() - _sentAt) + " ms");
        } else {
            serverItem.setSubLabel("Offline (" + code + ")");
        }
        WatchUi.requestUpdate();
    }
}

class SettingsDelegate extends WatchUi.Menu2InputDelegate {
    hidden var _m;

    function initialize(m) {
        Menu2InputDelegate.initialize();
        _m = m;
    }

    function onSelect(item) {
        var id = item.getId();
        if (id == :server) {
            _m.checkServer();
        } else if (id == :phone) {
            _m.refreshPhone();
        } else if (id == :pair) {
            var v = new PairView(_m);
            WatchUi.pushView(v, new PairDelegate(v), WatchUi.SLIDE_LEFT);
        } else if (id == :buzzes) {
            var b = new WatchUi.Menu2({ :title => "Test buzzes" });
            b.addItem(new WatchUi.MenuItem("Listening", "1 short", :listening, {}));
            b.addItem(new WatchUi.MenuItem("Ready to review", "2 short", :ready, {}));
            b.addItem(new WatchUi.MenuItem("Needs approval", "3 short", :approval, {}));
            b.addItem(new WatchUi.MenuItem("Done", "1 long", :done, {}));
            b.addItem(new WatchUi.MenuItem("Error", "2 long", :error, {}));
            WatchUi.pushView(b, new BuzzTestDelegate(), WatchUi.SLIDE_LEFT);
        }
    }

    function onBack() {
        WatchUi.popView(WatchUi.SLIDE_DOWN);
    }
}

// Settings → Test buzzes: select an item to feel its cue.
class BuzzTestDelegate extends WatchUi.Menu2InputDelegate {
    function initialize() { Menu2InputDelegate.initialize(); }

    function onSelect(item) {
        var id = item.getId();
        if (id == :listening) { Haptics.play(Haptics.LISTENING); }
        else if (id == :ready) { Haptics.play(Haptics.READY); }
        else if (id == :approval) { Haptics.play(Haptics.APPROVAL); }
        else if (id == :done) { Haptics.play(Haptics.DONE); }
        else if (id == :error) { Haptics.play(Haptics.ERROR); }
    }

    function onBack() { WatchUi.popView(WatchUi.SLIDE_RIGHT); }
}

// Watch-to-server pairing. Needed for direct uploads from the watch
// (native capture, Track A); the phone has its own pairing.
class PairView extends WatchUi.View {
    hidden var _pairing;
    hidden var _menu;

    function initialize(menu) {
        View.initialize();
        _menu = menu;
        _pairing = new Pairing();
        _pairing.listener = method(:onPairing);
    }

    function onShow() {
        if (!Api.isPaired() && _pairing.code == null) { _pairing.start(); }
    }

    function onHide() {
        _pairing.stop();
        _menu.refreshPhone();
    }

    function onPairing() as Void {
        WatchUi.requestUpdate();
    }

    function onUpdate(dc) {
        var w = dc.getWidth();
        var h = dc.getHeight();
        var cx = w / 2;
        Theme.clear(dc);
        Theme.text(dc, cx, h * 18 / 100, Gfx.FONT_XTINY, "Watch pairing", Theme.MUTED);
        if (Api.isPaired()) {
            Theme.check(dc, cx, h * 42 / 100, w * 10 / 100, Theme.GREEN_TEXT);
            Theme.text(dc, cx, h * 60 / 100, Gfx.FONT_MEDIUM, "Paired", Theme.FG);
            Theme.wrapped(dc, cx, h * 76 / 100, w * 66 / 100, h * 14 / 100, Gfx.FONT_XTINY, "To unpair, remove it on your phone: Setup, Devices", Theme.MUTED);
            return;
        }
        if (_pairing.code != null) {
            Theme.text(dc, cx, h * 40 / 100, Gfx.FONT_XTINY, "Pairing code", Theme.MUTED);
            Theme.text(dc, cx, h * 52 / 100, Gfx.FONT_NUMBER_MEDIUM, _pairing.code, Theme.FG);
            Theme.wrapped(dc, cx, h * 72 / 100, w * 66 / 100, h * 14 / 100, Gfx.FONT_XTINY, "Enter it on your phone: Setup, Devices", Theme.MUTED);
        } else {
            Theme.wrapped(dc, cx, h * 50 / 100, w * 70 / 100, h * 30 / 100, Gfx.FONT_SMALL, _pairing.status.length() > 0 ? _pairing.status : "Starting…", Theme.FG);
        }
    }
}

class PairDelegate extends WatchUi.BehaviorDelegate {
    hidden var _v;
    function initialize(v) { BehaviorDelegate.initialize(); _v = v; }
    function onBack() { WatchUi.popView(WatchUi.SLIDE_RIGHT); return true; }
}
