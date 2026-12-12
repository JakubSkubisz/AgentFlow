// Screens 1-4 and the error screen: the voice loop that is verified on hardware.
using Toybox.Graphics as Gfx;
using Toybox.Lang;
using Toybox.System;
using Toybox.Timer;
using Toybox.WatchUi;

// Hold-to-talk: START let go on any voice screen ends a hold; select events from the
// press that started the recording are ignored (Session.selectIgnored).
class VoiceDelegate extends WatchUi.BehaviorDelegate {
    function initialize() { BehaviorDelegate.initialize(); }

    function onKeyReleased(evt as WatchUi.KeyEvent) as Lang.Boolean {
        if (evt.getKey() == WatchUi.KEY_ENTER) { return Nav.session.releaseStart(); }
        return false;
    }
}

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
        var n = Nav.session.waiting;
        if (n > 0) {
            Theme.text(dc, cx, h * 23 / 100, Gfx.FONT_XTINY, n + " waiting to send", Theme.AMBER);
        } else {
            Theme.text(dc, cx, h * 23 / 100, Gfx.FONT_XTINY, "Hold START to talk", Theme.MUTED);
        }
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

class HomeDelegate extends VoiceDelegate {
    hidden var _v;
    function initialize(v) { VoiceDelegate.initialize(); _v = v; }

    function onKeyPressed(evt as WatchUi.KeyEvent) as Lang.Boolean {
        if (evt.getKey() == WatchUi.KEY_ENTER) {
            Nav.session.pressStart();
            return true;
        }
        return false;
    }

    function onSelect() {
        if (!Nav.session.selectIgnored()) { Nav.session.start(); }
        return true;
    }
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
            Theme.text(dc, cx, h * 82 / 100, Gfx.FONT_XTINY, s.holdDown ? "Keep holding" : "Back to cancel", Theme.MUTED);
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
        Theme.text(dc, cx, h * 82 / 100, Gfx.FONT_XTINY, s.holding() ? "Let go to stop" : "Start or tap to stop",
                   s.holding() ? Theme.FG : Theme.MUTED);
    }
}

class RecordingDelegate extends VoiceDelegate {
    function initialize() { VoiceDelegate.initialize(); }
    function onSelect() {
        if (!Nav.session.selectIgnored()) { Nav.session.stop(); }
        return true;
    }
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

class ProcessingDelegate extends VoiceDelegate {
    function initialize() { VoiceDelegate.initialize(); }
    function onSelect() { return true; }
    function onBack() { Nav.session.discard(); return true; }
}

// ---------- 4 Review ----------

// Save (START, default) keeps it as a note in Thoughts; Ask (UP) picks an agent;
// Redo (DOWN) drops it and records again (ADR 0004). Back also keeps it as a note.
class ReviewView extends WatchUi.View {
    var saveX = 0;
    var askX = 0;
    var redoX = 0;
    var btnY = 0;
    var btnW = 0;
    const BTN_H = 44;

    function initialize() { View.initialize(); }

    function onUpdate(dc) {
        var w = dc.getWidth();
        var h = dc.getHeight();
        var cx = w / 2;
        btnW = w * 26 / 100;
        var gap = w * 3 / 100;
        btnY = h * 68 / 100;
        saveX = cx - btnW - gap;
        askX = cx;
        redoX = cx + btnW + gap;
        Theme.clear(dc);
        var label = Nav.session.transcriptCleaned ? "Cleaned up" : "You said";
        if (Nav.session.isShort()) {
            Theme.text(dc, cx, h * 15 / 100, Gfx.FONT_XTINY, label + " · short", Theme.AMBER);
        } else {
            Theme.text(dc, cx, h * 15 / 100, Gfx.FONT_XTINY, label, Theme.MUTED);
        }
        Theme.wrapped(dc, cx, h * 40 / 100, w * 80 / 100, h * 36 / 100, Gfx.FONT_TINY, Nav.session.transcript, Theme.FG);
        Theme.pill(dc, saveX, btnY, btnW, BTN_H, Theme.GREEN, "Save", 0xEAF3DE);
        Theme.pill(dc, askX, btnY, btnW, BTN_H, Theme.PURPLE, "Ask", Theme.FG);
        Theme.pill(dc, redoX, btnY, btnW, BTN_H, Theme.SURFACE, "Redo", Theme.FG);
        Theme.text(dc, cx, h * 81 / 100, Gfx.FONT_XTINY, "Up: ask · Down: redo", Theme.MUTED);
    }
}

class ReviewDelegate extends VoiceDelegate {
    hidden var _v;
    function initialize(v) { VoiceDelegate.initialize(); _v = v; }

    function onSelect() {
        if (!Nav.session.selectIgnored()) { Nav.session.save(); }
        return true;
    }
    function onPreviousPage() { Nav.agents(); return true; }
    function onNextPage() { Nav.session.redo(); return true; }
    function onBack() { Nav.session.discard(); return true; }

    function onTap(evt as WatchUi.ClickEvent) as Lang.Boolean {
        var p = evt.getCoordinates();
        if (Theme.hit(p[0], p[1], _v.saveX, _v.btnY, _v.btnW, _v.BTN_H)) {
            Nav.session.save();
        } else if (Theme.hit(p[0], p[1], _v.askX, _v.btnY, _v.btnW, _v.BTN_H)) {
            Nav.agents();
        } else if (Theme.hit(p[0], p[1], _v.redoX, _v.btnY, _v.btnW, _v.BTN_H)) {
            Nav.session.redo();
        }
        return true;
    }
}

// ---------- Saved ----------
// Short confirmation, then back to Home by itself.

class SavedView extends WatchUi.View {
    var title;
    var sub;
    hidden var _timer = null;

    function initialize(t, s) {
        View.initialize();
        title = t;
        sub = s;
    }

    function onShow() {
        _timer = new Timer.Timer();
        _timer.start(method(:onDone), 2500, false);
    }

    function onHide() {
        if (_timer != null) { _timer.stop(); _timer = null; }
    }

    function onDone() as Void { Nav.home(); }

    function onUpdate(dc) {
        var w = dc.getWidth();
        var h = dc.getHeight();
        var cx = w / 2;
        Theme.clear(dc);
        Theme.check(dc, cx, h * 32 / 100, w * 10 / 100, Theme.GREEN_TEXT);
        Theme.text(dc, cx, h * 53 / 100, Gfx.FONT_SMALL, title, Theme.FG);
        Theme.wrapped(dc, cx, h * 69 / 100, w * 74 / 100, h * 22 / 100, Gfx.FONT_XTINY, sub, Theme.MUTED);
    }
}

class SavedDelegate extends VoiceDelegate {
    function initialize() { VoiceDelegate.initialize(); }
    function onSelect() {
        if (!Nav.session.selectIgnored()) { Nav.home(); }
        return true;
    }
    function onBack() { Nav.home(); return true; }
    function onTap(evt as WatchUi.ClickEvent) as Lang.Boolean { Nav.home(); return true; }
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
        btnY = h * 77 / 100;
        Theme.clear(dc);
        Theme.cross(dc, cx, h * 22 / 100, w * 8 / 100, Theme.RED);
        Theme.wrapped(dc, cx, h * 49 / 100, w * 84 / 100, h * 38 / 100, Gfx.FONT_TINY, Nav.session.error, Theme.FG);
        Theme.pill(dc, cx, btnY, btnW, BTN_H, Theme.SURFACE, "Try again", Theme.FG);
    }
}

class ErrorDelegate extends VoiceDelegate {
    hidden var _v;
    function initialize(v) { VoiceDelegate.initialize(); _v = v; }

    function onSelect() {
        if (!Nav.session.selectIgnored()) { Nav.session.start(); }
        return true;
    }
    function onBack() { Nav.session.discard(); return true; }

    function onTap(evt as WatchUi.ClickEvent) as Lang.Boolean {
        var p = evt.getCoordinates();
        if (Theme.hit(p[0], p[1], _v.cx, _v.btnY, _v.btnW, _v.BTN_H)) {
            Nav.session.start();
        }
        return true;
    }
}

// ---------- Short recording: explicit Send ----------
// Fewer than 3 words (often a stray press) never go to an agent without this step.
class ShortSendView extends WatchUi.View {
    var agent;
    var sendX = 0;
    var backX = 0;
    var btnY = 0;
    var btnW = 0;
    const BTN_H = 44;

    function initialize(a) { View.initialize(); agent = a; }

    function onUpdate(dc) {
        var w = dc.getWidth();
        var h = dc.getHeight();
        var cx = w / 2;
        btnW = w * 30 / 100;
        var gap = w * 3 / 100;
        btnY = h * 70 / 100;
        sendX = cx - btnW / 2 - gap;
        backX = cx + btnW / 2 + gap;
        var n = Nav.session.wordCount();
        Theme.clear(dc);
        Theme.text(dc, cx, h * 15 / 100, Gfx.FONT_XTINY, "Only " + n + (n == 1 ? " word" : " words"), Theme.AMBER);
        Theme.wrapped(dc, cx, h * 33 / 100, w * 76 / 100, h * 18 / 100, Gfx.FONT_TINY, "\"" + Nav.session.transcript + "\"", Theme.FG);
        var q = "Type on Mac".equals(agent) ? "Type it on your Mac?" : "Send to " + agent + "?";
        Theme.text(dc, cx, h * 52 / 100, Gfx.FONT_XTINY, q, Theme.MUTED);
        Theme.pill(dc, sendX, btnY, btnW, BTN_H, Theme.PURPLE, "Send", Theme.FG);
        Theme.pill(dc, backX, btnY, btnW, BTN_H, Theme.SURFACE, "Back", Theme.FG);
        Theme.text(dc, cx, h * 83 / 100, Gfx.FONT_XTINY, "Start: send", Theme.MUTED);
    }
}

class ShortSendDelegate extends WatchUi.BehaviorDelegate {
    hidden var _v;
    function initialize(v) { BehaviorDelegate.initialize(); _v = v; }

    function onSelect() { Nav.session.ask(_v.agent); return true; }
    function onBack() { Nav.review(); return true; }

    function onTap(evt as WatchUi.ClickEvent) as Lang.Boolean {
        var p = evt.getCoordinates();
        if (Theme.hit(p[0], p[1], _v.sendX, _v.btnY, _v.btnW, _v.BTN_H)) {
            Nav.session.ask(_v.agent);
        } else if (Theme.hit(p[0], p[1], _v.backX, _v.btnY, _v.btnW, _v.BTN_H)) {
            Nav.review();
        }
        return true;
    }
}
