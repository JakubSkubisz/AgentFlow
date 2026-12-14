// Sending a reviewed thought somewhere: the destination picker, the wait, Claude Code's
// permission prompt and the answer. Real screens: the phone does the work
// (Ask Claude ADR 0008, Claude Code ADR 0009, Type on Mac, Notion ADR 0019).
using Toybox.Graphics as Gfx;
using Toybox.Lang;
using Toybox.System;
using Toybox.Timer;
using Toybox.WatchUi;

// ---------- Send to (destination picker) ----------
// One destination at a time, large, with its neighbours above and below: fits any
// screen size and any number of destinations. Up/Down move, Start chooses.
class AgentView extends WatchUi.View {
    const AGENTS = ["Claude", "Claude Code", "Type on Mac", "Notion"];
    const SUBS = ["Answers on your phone", "Works on your Mac", "At your Mac's cursor", "Saves it as a page"];
    var sel = 0;
    var cx = 0;
    var cy = 0;
    var boxW = 0;
    var boxH = 0;

    function initialize() { View.initialize(); }

    function move(d) {
        sel = (sel + d + AGENTS.size()) % AGENTS.size();
        WatchUi.requestUpdate();
    }

    function onUpdate(dc) {
        var w = dc.getWidth();
        var h = dc.getHeight();
        var n = AGENTS.size();
        cx = w / 2;
        cy = h * 50 / 100;
        boxW = w * 76 / 100;
        boxH = h * 25 / 100;
        Theme.clear(dc);
        Theme.title(dc, "Send to", Theme.MUTED);
        Theme.text(dc, cx, h * 30 / 100, Gfx.FONT_XTINY, AGENTS[(sel + n - 1) % n], Theme.MUTED);
        dc.setColor(Theme.PURPLE, Theme.PURPLE);
        dc.fillRoundedRectangle(cx - boxW / 2, cy - boxH / 2, boxW, boxH, 20);
        Theme.text(dc, cx, cy - boxH * 17 / 100, Gfx.FONT_SMALL, AGENTS[sel], 0xEEEDFE);
        Theme.text(dc, cx, cy + boxH * 23 / 100, Gfx.FONT_XTINY, SUBS[sel], 0xCECBF6);
        Theme.text(dc, cx, h * 69 / 100, Gfx.FONT_XTINY, AGENTS[(sel + 1) % n], Theme.MUTED);
        // Position dots.
        var r = 5;
        var gap = 18;
        for (var i = 0; i < n; i++) {
            dc.setColor(i == sel ? Theme.FG : Theme.SURFACE, Gfx.COLOR_TRANSPARENT);
            dc.fillCircle(cx + (2 * i - n + 1) * gap / 2, h * 77 / 100, r);
        }
        Theme.hint(dc, "Start to choose");
    }
}

class AgentDelegate extends WatchUi.BehaviorDelegate {
    hidden var _v;
    function initialize(v) { BehaviorDelegate.initialize(); _v = v; }

    function onNextPage() { _v.move(1); return true; }
    function onPreviousPage() { _v.move(-1); return true; }
    function onSelect() { Nav.ask(_v.AGENTS[_v.sel]); return true; }
    function onBack() { Nav.review(); return true; }

    // Tap the box to choose; tap above or below it to move.
    function onTap(evt as WatchUi.ClickEvent) as Lang.Boolean {
        var y = evt.getCoordinates()[1];
        if (y < _v.cy - _v.boxH / 2) {
            _v.move(-1);
        } else if (y > _v.cy + _v.boxH / 2) {
            _v.move(1);
        } else {
            Nav.ask(_v.AGENTS[_v.sel]);
        }
        return true;
    }
}

// ---------- Working / Thinking / Sending ----------

class AskingView extends WatchUi.View {
    hidden var _timer = null;
    hidden var _tick = 0;

    function initialize() { View.initialize(); }

    function onShow() {
        _timer = new Timer.Timer();
        _timer.start(method(:onTick), 400, true);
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
        var verb = "Claude Code".equals(s.askAgent) ? "Working"
                 : ("Mac".equals(s.askAgent) || "Notion".equals(s.askAgent)) ? "Sending"
                 : "Reminders".equals(s.askAgent) ? "Adding" : "Thinking";
        // The timer sits by the name, so the two button hints get a line each (one line was too
        // wide for the round bottom edge: simulator, fr265 and fr265s).
        Theme.title(dc, s.askAgent + " · " + Theme.mmss(s.askElapsedMs()), Theme.MUTED);
        Theme.text(dc, cx, h * 32 / 100, Gfx.FONT_MEDIUM, verb, Theme.FG);
        // Three dots that light up in turn.
        var r = w * 18 / 1000 + 2;
        var gap = r * 4;
        for (var i = 0; i < 3; i++) {
            dc.setColor((_tick % 3) == i ? Theme.CORAL : Theme.SURFACE, Gfx.COLOR_TRANSPARENT);
            dc.fillCircle(cx + (i - 1) * gap, h * 45 / 100, r);
        }
        if (s.askStep.length() > 0) {
            Theme.wrapped(dc, cx, h * 59 / 100, w * 78 / 100, h * 21 / 100, Gfx.FONT_XTINY, s.askStep, Theme.FG);
        }
        Theme.text(dc, cx, h * 75 / 100, Gfx.FONT_XTINY, "Back: leave", Theme.MUTED);
        Theme.hint(dc, "Start: stop");
    }
}

// ADR 0027: Back leaves the task running (the watch buzzes when it ends or needs an OK);
// stopping it is START, then a confirm.
class AskingDelegate extends WatchUi.BehaviorDelegate {
    function initialize(v) { BehaviorDelegate.initialize(); }
    function onBack() { Nav.session.leaveAsk(); return true; }
    function onSelect() { Nav.stopAsk(); return true; }
}

// ---------- Stop? (ADR 0027) ----------

class StopAskView extends WatchUi.View {
    function initialize() { View.initialize(); }

    function onUpdate(dc) {
        var w = dc.getWidth();
        var h = dc.getHeight();
        var cx = w / 2;
        Theme.clear(dc);
        Theme.title(dc, Nav.session.askAgent, Theme.MUTED);
        Theme.text(dc, cx, h * 36 / 100, Gfx.FONT_MEDIUM, "Stop it?", Theme.FG);
        Theme.wrapped(dc, cx, h * 56 / 100, w * 74 / 100, h * 20 / 100, Gfx.FONT_XTINY,
                      "Nothing more will run. What's done stays done.", Theme.MUTED);
        Theme.hint(dc, "Start: stop · Back: no");
    }
}

class StopAskDelegate extends WatchUi.BehaviorDelegate {
    function initialize() { BehaviorDelegate.initialize(); }
    function onSelect() { Nav.session.cancelAsk(); return true; }
    function onBack() {
        if (Nav.session.asking()) { Nav.asking(); } else { Nav.home(); }
        return true;
    }
}

// ---------- Answer ----------

class AnswerView extends WatchUi.View {
    var text;
    var ok;

    function initialize(t, success) {
        View.initialize();
        text = t;
        ok = success;
    }

    function onShow() {
        Haptics.play(ok ? Haptics.DONE : Haptics.ERROR);
        Nav.session.mic.seen();     // ADR 0027: the phone stops keeping it for a later reopen
    }

    function onUpdate(dc) {
        var w = dc.getWidth();
        var h = dc.getHeight();
        var cx = w / 2;
        Theme.clear(dc);
        if (ok) {
            Theme.title(dc, Nav.session.askAgent, Theme.CORAL);
        } else {
            Theme.cross(dc, cx, h * 18 / 100, w * 6 / 100, Theme.MUTED);
        }
        Theme.wrapped(dc, cx, h * 45 / 100, w * 80 / 100, h * 38 / 100, Gfx.FONT_SMALL, text, Theme.FG);
        var agent = Nav.session.askAgent;
        var note = !ok || "Mac".equals(agent) ? "Saved in Thoughts"
                 : ("Notion".equals(agent) || "Reminders".equals(agent)) ? "Also in Thoughts" : "Full answer in Thoughts";
        Theme.text(dc, cx, h * 73 / 100, Gfx.FONT_XTINY, note, Theme.MUTED);
        Theme.hint(dc, "Start for home");
    }
}

class AnswerDelegate extends WatchUi.BehaviorDelegate {
    function initialize() { BehaviorDelegate.initialize(); }
    function onSelect() { Nav.session.discard(); return true; }
    function onBack() { Nav.session.discard(); return true; }
    function onTap(evt as WatchUi.ClickEvent) as Lang.Boolean { Nav.session.discard(); return true; }
}

// ---------- Claude Code permission prompt (ADR 0009, Phase 5) ----------
// Allow needs two presses; risky ones also ask "Are you sure?". Back or no answer denies,
// and the server denies on expiry too, so the watch can't be the weak link.
class AskApprovalView extends WatchUi.View {
    const TAIL = 56;            // characters of the end shown on "Are you sure?" (server: risk.WATCH_CHARS)
    // Steps: 0 = ask, 1 = armed ("press again"), 2 = "Are you sure?" (risky only)
    var step = 0;
    var choice = 1;            // 1 allow once, 2 always allow
    var allowX = 0;
    var denyX = 0;
    var btnY = 0;
    var btnW = 0;
    var alwaysY = 0;
    var alwaysW = 0;
    hidden var _timer = null;
    hidden var _left = 120;
    hidden var _armedAt = 0;
    hidden var _shownAt = 0;

    function initialize() {
        View.initialize();
        _left = Nav.session.approvalSecs - 3;   // a little margin for the trip back
        _shownAt = System.getTimer();
    }

    // A press already on its way when the prompt pops up must not count (review 2026-12-12).
    hidden function settled() { return System.getTimer() - _shownAt >= 1000; }

    function onShow() {
        if (_timer == null) {
            _timer = new Timer.Timer();
            _timer.start(method(:onTick), 1000, true);
            Haptics.play(Haptics.APPROVAL);
        }
    }

    function onHide() {
        if (_timer != null) { _timer.stop(); _timer = null; }
    }

    function onTick() as Void {
        _left -= 1;
        if (step > 0 && _left <= _armedAt - (step == 2 ? 10 : 3)) { step = 0; }   // un-arm if left alone
        if (_left <= 0) { onHide(); Nav.session.decide(0, false); return; }
        WatchUi.requestUpdate();
    }

    function canAlways() { return Nav.session.approvalAlways && !Nav.session.approvalRisky; }

    // Start / the green button: press once to arm, again to confirm; risky ones then ask
    // "Are you sure?" (Yes = the green button a third time).
    function allow() { if (settled()) { _press(1); } }

    function always() {
        if (!canAlways() || step == 2 || !settled()) { return; }
        _press(2);
    }

    hidden function _press(c) {
        if (step == 0 || choice != c) {
            step = 1;
            choice = c;
            _armedAt = _left;
            WatchUi.requestUpdate();
            return;
        }
        if (step == 1 && Nav.session.approvalRisky) {
            step = 2;
            _armedAt = _left;
            Haptics.play(Haptics.APPROVAL);
            WatchUi.requestUpdate();
            return;
        }
        onHide();
        Nav.session.decide(choice, step == 2);
    }

    function deny() {
        if (step == 2) { step = 0; WatchUi.requestUpdate(); return; }   // "No" on Are you sure?
        onHide();
        Nav.session.decide(0, false);
    }

    function onUpdate(dc) {
        var w = dc.getWidth();
        var h = dc.getHeight();
        var cx = w / 2;
        var s = Nav.session;
        btnW = w * 30 / 100;
        btnY = h * 72 / 100;
        allowX = cx - btnW / 2 - 6;
        denyX = cx + btnW / 2 + 6;
        alwaysY = h * Theme.HINT_Y / 100;
        alwaysW = w * 40 / 100;
        Theme.clear(dc);
        if (step == 2) {
            Theme.text(dc, cx, h * 18 / 100, Gfx.FONT_SMALL, "Are you sure?", Theme.RED);
            // Long commands: the first screen showed the start, this one shows the end (review F2).
            var t = s.approvalText;
            var long = t.length() > TAIL;
            Theme.wrapped(dc, cx, h * 40 / 100, w * 84 / 100, h * 29 / 100, Gfx.FONT_XTINY,
                          long ? "…" + t.substring(t.length() - TAIL, t.length()) : t, Theme.FG);
            Theme.text(dc, cx, h * 58 / 100, Gfx.FONT_XTINY, long ? "That's how it ends" : "Can't easily be undone", Theme.AMBER);
            Theme.pill(dc, allowX, btnY, btnW, Theme.BTN_H, Theme.RED, "Yes, run", 0xFCEBEB);
            Theme.pill(dc, denyX, btnY, btnW, Theme.BTN_H, Theme.SURFACE, "No", Theme.FG);
            Theme.hint(dc, "Back = No");
            return;
        }
        Theme.title(dc, "Claude Code wants to", s.approvalRisky ? Theme.RED : Theme.AMBER);
        // Long commands get the small font and the whole box (their end follows on "Are you sure?").
        var long = s.approvalText.length() > 48;
        Theme.wrapped(dc, cx, h * 39 / 100, w * (long ? 86 : 80) / 100, h * (long ? 31 : 27) / 100,
                      long ? Gfx.FONT_XTINY : Gfx.FONT_SMALL, s.approvalText, Theme.FG);
        var left = "Expires in " + Theme.mmss(_left * 1000);
        Theme.text(dc, cx, h * 58 / 100, Gfx.FONT_XTINY, s.approvalRisky ? "Risky · " + left : left,
                   s.approvalRisky ? Theme.RED : Theme.MUTED);
        var armedOnce = step == 1 && choice == 1;
        Theme.pill(dc, allowX, btnY, btnW, Theme.BTN_H, armedOnce ? 0x97C459 : Theme.GREEN, armedOnce ? "Confirm" : "Allow", armedOnce ? 0x173404 : 0xEAF3DE);
        Theme.pill(dc, denyX, btnY, btnW, Theme.BTN_H, 0xA32D2D, "Deny", 0xFCEBEB);
        if (canAlways()) {
            var armedAlways = step == 1 && choice == 2;
            Theme.pill(dc, cx, alwaysY, alwaysW, Theme.SMALL_BTN_H, armedAlways ? 0x97C459 : Theme.SURFACE,
                       armedAlways ? "Always: confirm" : "Always", armedAlways ? 0x173404 : Theme.FG);
        } else {
            Theme.hint(dc, step == 1 ? "Press start again" : "Back denies");
        }
    }
}

class AskApprovalDelegate extends WatchUi.BehaviorDelegate {
    hidden var _v;
    function initialize(v) { BehaviorDelegate.initialize(); _v = v; }

    function onSelect() { _v.allow(); return true; }
    function onBack() { _v.deny(); return true; }
    // Always is the DOWN button only, never a swipe (a swipe up is also "next page").
    function onNextPage() { return false; }
    function onKey(evt as WatchUi.KeyEvent) as Lang.Boolean {
        if (evt.getKey() == WatchUi.KEY_DOWN) { _v.always(); return true; }
        return false;
    }

    function onTap(evt as WatchUi.ClickEvent) as Lang.Boolean {
        var p = evt.getCoordinates();
        if (Theme.hit(p[0], p[1], _v.allowX, _v.btnY, _v.btnW, Theme.BTN_H)) {
            _v.allow();
        } else if (Theme.hit(p[0], p[1], _v.denyX, _v.btnY, _v.btnW, Theme.BTN_H)) {
            _v.deny();
        } else if (_v.canAlways() && Theme.hit(p[0], p[1], (_v.allowX + _v.denyX) / 2, _v.alwaysY, _v.alwaysW, Theme.SMALL_BTN_H)) {
            _v.always();
        }
        return true;
    }
}
