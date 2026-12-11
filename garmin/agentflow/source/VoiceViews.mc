// Screens 1-4 and the error screen: the voice loop that is verified on hardware.
using Toybox.Graphics as Gfx;
using Toybox.Lang;
using Toybox.System;
using Toybox.Timer;
using Toybox.WatchUi;

// ---------- 1 Home ----------

class HomeView extends WatchUi.View {
    var btnR = 0;
    var cx = 0;
    var cy = 0;
    var setY = 0;

    function initialize() { View.initialize(); }

    function onUpdate(dc) {
        var w = dc.getWidth();
        var h = dc.getHeight();
        cx = w / 2;
        cy = h * 48 / 100;
        btnR = w * 19 / 100;
        setY = h * 87 / 100;
        Theme.clear(dc);
        Theme.text(dc, cx, h * 15 / 100, Gfx.FONT_XTINY, "AgentFlow", Theme.MUTED);
        dc.setColor(Theme.CORAL, Theme.CORAL);
        dc.fillCircle(cx, cy, btnR);
        Theme.mic(dc, cx, cy, btnR, Theme.FG);
        var err = Nav.session.mic.readyError();
        if (err == null) {
            Theme.text(dc, cx, h * 74 / 100, Gfx.FONT_XTINY, Nav.session.micName() + " mic ready", Theme.GREEN_TEXT);
        } else {
            Theme.text(dc, cx, h * 74 / 100, Gfx.FONT_XTINY, "Phone not connected", Theme.RED);
        }
        Theme.pill(dc, cx, setY, w * 30 / 100, 30, Theme.SURFACE, "Settings", Theme.FG);
    }
}

class HomeDelegate extends WatchUi.BehaviorDelegate {
    hidden var _v;
    function initialize(v) { BehaviorDelegate.initialize(); _v = v; }

    function onSelect() { Nav.session.start(); return true; }
    function onMenu() { Nav.settings(); return true; }

    function onTap(evt as WatchUi.ClickEvent) as Lang.Boolean {
        var p = evt.getCoordinates();
        var dx = p[0] - _v.cx;
        var dy = p[1] - _v.cy;
        var r = _v.btnR + 20;
        if (dx * dx + dy * dy <= r * r) {
            Nav.session.start();
        } else if (p[1] > _v.setY - 30) {
            Nav.settings();
        }
        return true;
    }
}

// ---------- 2 Recording ----------

class RecordingView extends WatchUi.View {
    hidden var _timer = null;
    hidden var _tick = 0;

    function initialize() { View.initialize(); }

    function onShow() {
        _timer = new Timer.Timer();
        _timer.start(method(:onTick), 250, true);
    }

    function onHide() {
        if (_timer != null) { _timer.stop(); _timer = null; }
    }

    function onTick() as Void {
        _tick += 1;
        WatchUi.requestUpdate();
    }

    function onUpdate(dc) {
        var w = dc.getWidth();
        var h = dc.getHeight();
        var cx = w / 2;
        Theme.clear(dc);
        var s = Nav.session;
        if (s.state == S_STARTING) {
            dc.setColor(Theme.SURFACE, Gfx.COLOR_TRANSPARENT);
            dc.setPenWidth(6);
            dc.drawArc(cx, h / 2, w / 2 - 8, Gfx.ARC_CLOCKWISE, 90 - (_tick * 30) % 360, 30 - (_tick * 30) % 360);
            dc.setPenWidth(1);
            Theme.text(dc, cx, h * 44 / 100, Gfx.FONT_MEDIUM, "Starting…", Theme.FG);
            Theme.text(dc, cx, h * 58 / 100, Gfx.FONT_XTINY, "Waiting for " + s.micName(), Theme.MUTED);
            Theme.text(dc, cx, h * 82 / 100, Gfx.FONT_XTINY, "Back to cancel", Theme.MUTED);
            return;
        }
        // 30 s budget shown as a ring that empties.
        var ms = s.elapsedMs();
        var frac = ms >= 30000 ? 1.0 : ms / 30000.0;
        dc.setColor(Theme.SURFACE, Gfx.COLOR_TRANSPARENT);
        dc.setPenWidth(6);
        dc.drawCircle(cx, h / 2, w / 2 - 8);
        if (frac < 1.0) {
            dc.setColor(Theme.RED, Gfx.COLOR_TRANSPARENT);
            var end = 90 - (360 * (1.0 - frac)).toNumber();
            if (end != 90) { dc.drawArc(cx, h / 2, w / 2 - 8, Gfx.ARC_CLOCKWISE, 90, end); }
        }
        dc.setPenWidth(1);
        var on = (_tick / 2) % 2 == 0;
        dc.setColor(on ? Theme.RED : 0x791F1F, on ? Theme.RED : 0x791F1F);
        var lw = dc.getTextWidthInPixels("Listening", Gfx.FONT_SMALL);
        dc.fillCircle(cx - lw / 2 - 8, h * 30 / 100, 9);
        Theme.text(dc, cx + 12, h * 30 / 100, Gfx.FONT_SMALL, "Listening", 0xF09595);
        Theme.text(dc, cx, h * 50 / 100, Gfx.FONT_NUMBER_MEDIUM, Theme.mmss(ms), Theme.FG);
        Theme.text(dc, cx, h * 70 / 100, Gfx.FONT_XTINY, s.micName() + " mic", Theme.MUTED);
        Theme.text(dc, cx, h * 82 / 100, Gfx.FONT_XTINY, "Start or tap to stop", Theme.MUTED);
    }
}

class RecordingDelegate extends WatchUi.BehaviorDelegate {
    function initialize() { BehaviorDelegate.initialize(); }
    function onSelect() { Nav.session.stop(); return true; }
    function onBack() { Nav.session.cancel(); return true; }
}

// ---------- 3 Processing ----------

class ProcessingView extends WatchUi.View {
    hidden var _timer = null;
    hidden var _tick = 0;

    function initialize() { View.initialize(); }

    function onShow() {
        _timer = new Timer.Timer();
        _timer.start(method(:onTick), 120, true);
    }

    function onHide() {
        if (_timer != null) { _timer.stop(); _timer = null; }
    }

    function onTick() as Void {
        _tick += 1;
        WatchUi.requestUpdate();
    }

    function onUpdate(dc) {
        var w = dc.getWidth();
        var h = dc.getHeight();
        var cx = w / 2;
        Theme.clear(dc);
        var a = (_tick * 18) % 360;
        dc.setColor(Theme.BLUE, Gfx.COLOR_TRANSPARENT);
        dc.setPenWidth(8);
        dc.drawArc(cx, h / 2, w / 2 - 10, Gfx.ARC_CLOCKWISE, 90 - a, 0 - a);
        dc.setPenWidth(1);
        Theme.text(dc, cx, h * 44 / 100, Gfx.FONT_MEDIUM, "Transcribing…", Theme.FG);
        var s = Nav.session;
        var secs = (System.getTimer() - s.stoppedAt) / 100;
        Theme.text(dc, cx, h * 58 / 100, Gfx.FONT_XTINY, s.micName() + " · " + (secs / 10) + "." + (secs % 10) + " s", Theme.MUTED);
        Theme.text(dc, cx, h * 82 / 100, Gfx.FONT_XTINY, "Back to cancel", Theme.MUTED);
    }
}

class ProcessingDelegate extends WatchUi.BehaviorDelegate {
    function initialize() { BehaviorDelegate.initialize(); }
    function onSelect() { return true; }
    function onBack() { Nav.session.discard(); return true; }
}

// ---------- 4 Review ----------

class ReviewView extends WatchUi.View {
    var sendX = 0;
    var redoX = 0;
    var btnY = 0;
    var btnW = 0;
    const BTN_H = 44;

    function initialize() { View.initialize(); }

    function onUpdate(dc) {
        var w = dc.getWidth();
        var h = dc.getHeight();
        var cx = w / 2;
        btnW = w * 30 / 100;
        btnY = h * 72 / 100;
        sendX = cx - btnW / 2 - 6;
        redoX = cx + btnW / 2 + 6;
        Theme.clear(dc);
        Theme.text(dc, cx, h * 15 / 100, Gfx.FONT_XTINY, "You said", Theme.MUTED);
        Theme.wrapped(dc, cx, h * 42 / 100, w * 80 / 100, h * 40 / 100, Gfx.FONT_TINY, Nav.session.transcript, Theme.FG);
        Theme.pill(dc, sendX, btnY, btnW, BTN_H, Theme.GREEN, "Send", 0xEAF3DE);
        Theme.pill(dc, redoX, btnY, btnW, BTN_H, Theme.SURFACE, "Redo", Theme.FG);
        Theme.text(dc, cx, h * 84 / 100, Gfx.FONT_XTINY, "Down to redo", Theme.MUTED);
    }
}

class ReviewDelegate extends WatchUi.BehaviorDelegate {
    hidden var _v;
    function initialize(v) { BehaviorDelegate.initialize(); _v = v; }

    function onSelect() { Nav.agents(); return true; }
    function onNextPage() { Nav.session.start(); return true; }
    function onBack() { Nav.session.discard(); return true; }

    function onTap(evt as WatchUi.ClickEvent) as Lang.Boolean {
        var p = evt.getCoordinates();
        if (Theme.hit(p[0], p[1], _v.sendX, _v.btnY, _v.btnW, _v.BTN_H)) {
            Nav.agents();
        } else if (Theme.hit(p[0], p[1], _v.redoX, _v.btnY, _v.btnW, _v.BTN_H)) {
            Nav.session.start();
        }
        return true;
    }
}

// ---------- Error ----------

class ErrorView extends WatchUi.View {
    var cx = 0;
    var btnY = 0;
    var btnW = 0;
    const BTN_H = 44;

    function initialize() { View.initialize(); }

    function onUpdate(dc) {
        var w = dc.getWidth();
        var h = dc.getHeight();
        cx = w / 2;
        btnW = w * 40 / 100;
        btnY = h * 76 / 100;
        Theme.clear(dc);
        Theme.cross(dc, cx, h * 24 / 100, w * 8 / 100, Theme.RED);
        Theme.wrapped(dc, cx, h * 50 / 100, w * 80 / 100, h * 34 / 100, Gfx.FONT_TINY, Nav.session.error, Theme.FG);
        Theme.pill(dc, cx, btnY, btnW, BTN_H, Theme.SURFACE, "Try again", Theme.FG);
    }
}

class ErrorDelegate extends WatchUi.BehaviorDelegate {
    hidden var _v;
    function initialize(v) { BehaviorDelegate.initialize(); _v = v; }

    function onSelect() { Nav.session.start(); return true; }
    function onBack() { Nav.session.discard(); return true; }

    function onTap(evt as WatchUi.ClickEvent) as Lang.Boolean {
        var p = evt.getCoordinates();
        if (Theme.hit(p[0], p[1], _v.cx, _v.btnY, _v.btnW, _v.BTN_H)) {
            Nav.session.start();
        }
        return true;
    }
}
