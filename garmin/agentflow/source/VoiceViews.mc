// The voice loop: Home, Recording, Transcribing, Review, Saved, Error, and the
// short-recording check before sending.
using Toybox.Graphics as Gfx;
using Toybox.Lang;
using Toybox.System;
using Toybox.Timer;
using Toybox.WatchUi;

// ---------- Home ----------

class HomeView extends WatchUi.View {
    var btnR = 0;
    var cx = 0;
    var cy = 0;
    var setY = 0;

    function initialize() { View.initialize(); }

    // ADR 0027: each time Home shows, the phone says what the watch missed (an approval, a
    // result, or, right after AgentFlow opens, a task still running).
    function onShow() { Nav.session.onHome(); }

    function onUpdate(dc) {
        var w = dc.getWidth();
        var h = dc.getHeight();
        cx = w / 2;
        cy = h * 48 / 100;
        btnR = w * 19 / 100;
        setY = h * Theme.HINT_Y / 100;
        Theme.clear(dc);
        var n = Nav.session.waiting;
        var bg = Nav.session.bgAgent;
        if (bg.length() > 0) {
            Theme.title(dc, bg + " working", Theme.CORAL);          // ADR 0027: left running
        } else if (n > 0) {
            Theme.title(dc, n + " waiting to send", Theme.AMBER);   // replaces the name while it matters
        } else {
            Theme.title(dc, "AgentFlow", Theme.MUTED);
        }
        dc.setColor(Theme.CORAL, Theme.CORAL);
        dc.fillCircle(cx, cy, btnR);
        Theme.mic(dc, cx, cy, btnR, Theme.FG);
        var err = Nav.session.mic.readyError();
        if (err == null && bg.length() > 0) {
            Theme.text(dc, cx, h * 74 / 100, Gfx.FONT_XTINY, "Down: see progress", Theme.MUTED);
        } else if (err == null) {
            Theme.text(dc, cx, h * 74 / 100, Gfx.FONT_XTINY, Nav.session.micName() + " mic ready", Theme.GREEN_TEXT);
        } else {
            Theme.text(dc, cx, h * 74 / 100, Gfx.FONT_XTINY, "Phone not connected", Theme.RED);
        }
        Theme.pill(dc, cx, setY, w * 32 / 100, Theme.SMALL_BTN_H, Theme.SURFACE, "Settings", Theme.FG);
    }
}

class HomeDelegate extends WatchUi.BehaviorDelegate {
    hidden var _v;
    function initialize(v) { BehaviorDelegate.initialize(); _v = v; }

    function onSelect() { Nav.session.start(); return true; }
    function onMenu() { Nav.settings(); return true; }
    // ADR 0027: DOWN shows the task left running (a swipe up on touch watches too).
    function onNextPage() {
        if (Nav.session.bgAgent.length() == 0) { return false; }
        Nav.session.resumeAsk();
        return true;
    }

    function onTap(evt as WatchUi.ClickEvent) as Lang.Boolean {
        var p = evt.getCoordinates();
        var dx = p[0] - _v.cx;
        var dy = p[1] - _v.cy;
        var r = _v.btnR + 20;
        if (dx * dx + dy * dy <= r * r) {
            Nav.session.start();
        } else if (p[1] > _v.setY - Theme.SMALL_BTN_H) {
            Nav.settings();
        }
        return true;
    }
}

// ---------- Recording ----------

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
            Theme.hint(dc, "Back to cancel");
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
        Theme.hint(dc, "Start or tap to stop");
    }
}

class RecordingDelegate extends WatchUi.BehaviorDelegate {
    function initialize() { BehaviorDelegate.initialize(); }
    function onSelect() { Nav.session.stop(); return true; }
    function onBack() { Nav.session.cancel(); return true; }
}

// ---------- Transcribing ----------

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
        Theme.hint(dc, "Back to cancel");
    }
}

class ProcessingDelegate extends WatchUi.BehaviorDelegate {
    function initialize() { BehaviorDelegate.initialize(); }
    function onSelect() { return true; }
    function onBack() { Nav.session.discard(); return true; }
}

// ---------- Review ----------

// Save (START, default) keeps it as a note in Thoughts; Ask (UP) picks a destination;
// Redo (DOWN) drops it and records again (ADR 0004). Back also keeps it as a note.
// A destination spoken first ("Notion, …", ADR 0021) makes Send the default instead.
class ReviewView extends WatchUi.View {
    var saveX = 0;
    var askX = 0;
    var redoX = 0;
    var btnY = 0;
    var btnW = 0;
    function initialize() { View.initialize(); }

    // Redo: the DOWN button or a tap, never a swipe (review 2026-12-12, F4). One press: the phone
    // keeps the capture it replaces until the new one is saved, so nothing is lost by mistake.
    function redo() { Nav.session.redo(); }

    function onUpdate(dc) {
        var w = dc.getWidth();
        var h = dc.getHeight();
        var cx = w / 2;
        btnW = w * 26 / 100;
        var gap = w * 3 / 100;
        btnY = h * 70 / 100;
        saveX = cx - btnW - gap;
        askX = cx;
        redoX = cx + btnW + gap;
        Theme.clear(dc);
        var routed = Nav.session.route.length() > 0;
        var reminder = "Reminder".equals(Nav.session.route);       // ADR 0026: "Remind me …"
        var label = routed ? ("Type on Mac".equals(Nav.session.route) ? "To your Mac" : reminder ? "Reminder" : "To " + Nav.session.route)
                           : (Nav.session.transcriptCleaned ? "Cleaned up" : "You said");
        if (Nav.session.isShort()) {
            Theme.title(dc, label + " · short", Theme.AMBER);
        } else {
            Theme.title(dc, label, routed ? Theme.CORAL : Theme.MUTED);
        }
        Theme.wrapped(dc, cx, h * 41 / 100, w * 80 / 100, h * 36 / 100, Gfx.FONT_TINY, Nav.session.transcript, Theme.FG);
        if (routed) {
            // ADR 0021: the spoken destination is the default; Save and the other agents stay one step away.
            Theme.pill(dc, saveX, btnY, btnW, Theme.BTN_H, Theme.PURPLE, reminder ? "Set" : "Send", Theme.FG);
            Theme.pill(dc, askX, btnY, btnW, Theme.BTN_H, Theme.GREEN, "Save", 0xEAF3DE);
        } else {
            Theme.pill(dc, saveX, btnY, btnW, Theme.BTN_H, Theme.GREEN, "Save", 0xEAF3DE);
            Theme.pill(dc, askX, btnY, btnW, Theme.BTN_H, Theme.PURPLE, "Ask", Theme.FG);
        }
        Theme.pill(dc, redoX, btnY, btnW, Theme.BTN_H, Theme.SURFACE, "Redo", Theme.FG);
        Theme.hint(dc, reminder ? "Start: set · Up: other" : routed ? "Start: send · Up: other" : "Up: ask · Down: redo");
    }
}

class ReviewDelegate extends WatchUi.BehaviorDelegate {
    hidden var _v;
    function initialize(v) { BehaviorDelegate.initialize(); _v = v; }

    function routed() { return Nav.session.route.length() > 0; }

    function onSelect() {
        if (routed()) { Nav.ask(Nav.session.route); } else { Nav.session.save(); }
        return true;
    }
    function onPreviousPage() { Nav.agents(); return true; }
    // Not a behaviour: a swipe up is also "next page" on touch watches. Only the DOWN button
    // reaches onKey (the SDK calls onKey when the behaviour returns false).
    function onNextPage() { return false; }
    function onKey(evt as WatchUi.KeyEvent) as Lang.Boolean {
        if (evt.getKey() == WatchUi.KEY_DOWN) { _v.redo(); return true; }
        return false;
    }
    function onBack() { Nav.session.discard(); return true; }

    function onTap(evt as WatchUi.ClickEvent) as Lang.Boolean {
        var p = evt.getCoordinates();
        if (Theme.hit(p[0], p[1], _v.saveX, _v.btnY, _v.btnW, Theme.BTN_H)) {
            if (routed()) { Nav.ask(Nav.session.route); } else { Nav.session.save(); }
        } else if (Theme.hit(p[0], p[1], _v.askX, _v.btnY, _v.btnW, Theme.BTN_H)) {
            if (routed()) { Nav.session.save(); } else { Nav.agents(); }
        } else if (Theme.hit(p[0], p[1], _v.redoX, _v.btnY, _v.btnW, Theme.BTN_H)) {
            _v.redo();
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

class SavedDelegate extends WatchUi.BehaviorDelegate {
    function initialize() { BehaviorDelegate.initialize(); }
    function onSelect() { Nav.home(); return true; }
    function onBack() { Nav.home(); return true; }
    function onTap(evt as WatchUi.ClickEvent) as Lang.Boolean { Nav.home(); return true; }
}

// ---------- Error ----------

class ErrorView extends WatchUi.View {
    var cx = 0;
    var btnY = 0;
    var btnW = 0;

    function initialize() { View.initialize(); }

    function onUpdate(dc) {
        var w = dc.getWidth();
        var h = dc.getHeight();
        cx = w / 2;
        btnW = w * 40 / 100;
        btnY = h * 74 / 100;
        Theme.clear(dc);
        Theme.cross(dc, cx, h * 20 / 100, w * 8 / 100, Theme.RED);
        Theme.wrapped(dc, cx, h * 46 / 100, w * 84 / 100, h * 32 / 100, Gfx.FONT_TINY, Nav.session.error, Theme.FG);
        Theme.pill(dc, cx, btnY, btnW, Theme.BTN_H, Theme.SURFACE, "Try again", Theme.FG);
        Theme.hint(dc, "Back for home");
    }
}

class ErrorDelegate extends WatchUi.BehaviorDelegate {
    hidden var _v;
    function initialize(v) { BehaviorDelegate.initialize(); _v = v; }

    function onSelect() { Nav.session.start(); return true; }
    function onBack() { Nav.session.discard(); return true; }

    function onTap(evt as WatchUi.ClickEvent) as Lang.Boolean {
        var p = evt.getCoordinates();
        if (Theme.hit(p[0], p[1], _v.cx, _v.btnY, _v.btnW, Theme.BTN_H)) {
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
        Theme.title(dc, "Only " + n + (n == 1 ? " word" : " words"), Theme.AMBER);
        Theme.wrapped(dc, cx, h * 33 / 100, w * 76 / 100, h * 18 / 100, Gfx.FONT_TINY, "\"" + Nav.session.transcript + "\"", Theme.FG);
        var q = "Type on Mac".equals(agent) ? "Type it on your Mac?" : "Send to " + agent + "?";
        Theme.text(dc, cx, h * 52 / 100, Gfx.FONT_XTINY, q, Theme.MUTED);
        Theme.pill(dc, sendX, btnY, btnW, Theme.BTN_H, Theme.PURPLE, "Send", Theme.FG);
        Theme.pill(dc, backX, btnY, btnW, Theme.BTN_H, Theme.SURFACE, "Back", Theme.FG);
        Theme.hint(dc, "Start: send");
    }
}

class ShortSendDelegate extends WatchUi.BehaviorDelegate {
    hidden var _v;
    function initialize(v) { BehaviorDelegate.initialize(); _v = v; }

    function onSelect() { Nav.session.ask(_v.agent); return true; }
    function onBack() { Nav.review(); return true; }

    function onTap(evt as WatchUi.ClickEvent) as Lang.Boolean {
        var p = evt.getCoordinates();
        if (Theme.hit(p[0], p[1], _v.sendX, _v.btnY, _v.btnW, Theme.BTN_H)) {
            Nav.session.ask(_v.agent);
        } else if (Theme.hit(p[0], p[1], _v.backX, _v.btnY, _v.btnW, Theme.BTN_H)) {
            Nav.review();
        }
        return true;
    }
}
