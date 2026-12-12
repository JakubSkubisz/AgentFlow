// Ask Claude (Phase 3, docs/adr/0008-phase3-ask-claude.md). Real screens, not a
// preview: the phone sends the transcript to the server, which asks Claude.
using Toybox.Graphics as Gfx;
using Toybox.Lang;
using Toybox.Timer;
using Toybox.WatchUi;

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
        var code = "Claude Code".equals(s.askAgent);
        Theme.text(dc, cx, h * 28 / 100, Gfx.FONT_XTINY, s.askAgent, Theme.MUTED);
        Theme.text(dc, cx, h * 40 / 100, Gfx.FONT_MEDIUM, code ? "Working" : ("Mac".equals(s.askAgent) || "Notion".equals(s.askAgent)) ? "Sending" : "Thinking", Theme.FG);
        // Three dots that light up in turn.
        var r = w * 18 / 1000 + 2;
        var gap = r * 4;
        for (var i = 0; i < 3; i++) {
            var on = (_tick % 3) == i;
            dc.setColor(on ? Theme.CORAL : Theme.SURFACE, Gfx.COLOR_TRANSPARENT);
            dc.fillCircle(cx + (i - 1) * gap, h * 55 / 100, r);
        }
        if (s.askStep.length() > 0) {
            Theme.wrapped(dc, cx, h * 65 / 100, w * 72 / 100, h * 9 / 100, Gfx.FONT_XTINY, s.askStep, Theme.FG);
        }
        Theme.text(dc, cx, h * 74 / 100, Gfx.FONT_XTINY, Theme.mmss(s.askElapsedMs()), Theme.MUTED);
        Theme.text(dc, cx, h * 84 / 100, Gfx.FONT_XTINY, "Back to cancel", Theme.MUTED);
    }
}

class AskingDelegate extends WatchUi.BehaviorDelegate {
    function initialize(v) { BehaviorDelegate.initialize(); }
    function onBack() { Nav.session.cancelAsk(); return true; }
    function onSelect() { return true; }
}

class AnswerView extends WatchUi.View {
    var text;
    var ok;

    function initialize(t, success) {
        View.initialize();
        text = t;
        ok = success;
    }

    function onShow() { Haptics.play(ok ? Haptics.DONE : Haptics.ERROR); }

    function onUpdate(dc) {
        var w = dc.getWidth();
        var h = dc.getHeight();
        var cx = w / 2;
        Theme.clear(dc);
        if (ok) {
            Theme.text(dc, cx, h * 17 / 100, Gfx.FONT_XTINY, Nav.session.askAgent, Theme.CORAL);
        } else {
            Theme.cross(dc, cx, h * 19 / 100, w * 6 / 100, Theme.MUTED);
        }
        Theme.wrapped(dc, cx, h * 46 / 100, w * 80 / 100, h * 40 / 100, Gfx.FONT_SMALL, text, Theme.FG);
        Theme.text(dc, cx, h * 74 / 100, Gfx.FONT_XTINY, ok && !"Mac".equals(Nav.session.askAgent) ? "Full report in Thoughts" : "Saved in Thoughts", Theme.MUTED);
        Theme.text(dc, cx, h * 85 / 100, Gfx.FONT_XTINY, "Start for home", Theme.MUTED);
    }
}

class AnswerDelegate extends WatchUi.BehaviorDelegate {
    function initialize() { BehaviorDelegate.initialize(); }
    function onSelect() { Nav.session.discard(); return true; }
    function onBack() { Nav.session.discard(); return true; }
    function onTap(evt as WatchUi.ClickEvent) as Lang.Boolean { Nav.session.discard(); return true; }
}

// Claude Code permission prompt (ADR 0009). Allow needs two presses; Back or no
// answer denies. The server also denies on expiry, so the watch can't be the weak link.
class AskApprovalView extends WatchUi.View {
    // Steps: 0 = ask, 1 = armed ("press again"), 2 = "Are you sure?" (risky only, Phase 5)
    var step = 0;
    var choice = 1;            // 1 allow once, 2 always allow (Phase 5)
    var allowX = 0;
    var denyX = 0;
    var btnY = 0;
    var btnW = 0;
    var alwaysY = 0;
    var alwaysW = 0;
    const BTN_H = 44;
    hidden var _timer = null;
    hidden var _left = 120;
    hidden var _armedAt = 0;

    function initialize() {
        View.initialize();
        _left = Nav.session.approvalSecs - 3;   // a little margin for the trip back
    }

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
    function allow() { _press(1); }

    function always() {
        if (!canAlways() || step == 2) { return; }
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
        btnY = h * 70 / 100;
        allowX = cx - btnW / 2 - 6;
        denyX = cx + btnW / 2 + 6;
        alwaysY = h * 85 / 100;
        alwaysW = w * 40 / 100;
        Theme.clear(dc);
        if (step == 2) {
            Theme.text(dc, cx, h * 20 / 100, Gfx.FONT_SMALL, "Are you sure?", Theme.RED);
            Theme.wrapped(dc, cx, h * 41 / 100, w * 74 / 100, h * 22 / 100, Gfx.FONT_XTINY, s.approvalText, Theme.FG);
            Theme.text(dc, cx, h * 56 / 100, Gfx.FONT_XTINY, "This can't easily be undone", Theme.AMBER);
            Theme.pill(dc, allowX, btnY, btnW, BTN_H, Theme.RED, "Yes, run", 0xFCEBEB);
            Theme.pill(dc, denyX, btnY, btnW, BTN_H, Theme.SURFACE, "No", Theme.FG);
            Theme.text(dc, cx, h * 85 / 100, Gfx.FONT_XTINY, "Back = No", Theme.MUTED);
            return;
        }
        Theme.text(dc, cx, h * 21 / 100, Gfx.FONT_XTINY, s.approvalRisky ? "Risky: Claude Code wants to" : "Claude Code wants to",
                   s.approvalRisky ? Theme.RED : Theme.AMBER);
        Theme.wrapped(dc, cx, h * 38 / 100, w * 74 / 100, h * 20 / 100, Gfx.FONT_SMALL, s.approvalText, Theme.FG);
        Theme.text(dc, cx, h * 54 / 100, Gfx.FONT_XTINY, "Expires in " + Theme.mmss(_left * 1000), Theme.MUTED);
        var armedOnce = step == 1 && choice == 1;
        Theme.pill(dc, allowX, btnY, btnW, BTN_H, armedOnce ? 0x97C459 : Theme.GREEN, armedOnce ? "Confirm" : "Allow", armedOnce ? 0x173404 : 0xEAF3DE);
        Theme.pill(dc, denyX, btnY, btnW, BTN_H, 0xA32D2D, "Deny", 0xFCEBEB);
        if (canAlways()) {
            var armedAlways = step == 1 && choice == 2;
            Theme.pill(dc, cx, alwaysY, alwaysW, 36, armedAlways ? 0x97C459 : Theme.SURFACE,
                       armedAlways ? "Always: confirm" : "Always", armedAlways ? 0x173404 : Theme.FG);
        } else {
            Theme.text(dc, cx, h * 84 / 100, Gfx.FONT_XTINY, step == 1 ? "Press start again" : "Back denies", Theme.MUTED);
        }
    }
}

class AskApprovalDelegate extends WatchUi.BehaviorDelegate {
    hidden var _v;
    function initialize(v) { BehaviorDelegate.initialize(); _v = v; }

    function onSelect() { _v.allow(); return true; }
    function onBack() { _v.deny(); return true; }
    function onNextPage() { _v.always(); return true; }      // Down button: Always (Phase 5)

    function onTap(evt as WatchUi.ClickEvent) as Lang.Boolean {
        var p = evt.getCoordinates();
        if (Theme.hit(p[0], p[1], _v.allowX, _v.btnY, _v.btnW, _v.BTN_H)) {
            _v.allow();
        } else if (Theme.hit(p[0], p[1], _v.denyX, _v.btnY, _v.btnW, _v.BTN_H)) {
            _v.deny();
        } else if (_v.canAlways() && Theme.hit(p[0], p[1], (_v.allowX + _v.denyX) / 2, _v.alwaysY, _v.alwaysW, 36)) {
            _v.always();
        }
        return true;
    }
}
