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
        Theme.text(dc, cx, h * 30 / 100, Gfx.FONT_XTINY, "Claude", Theme.MUTED);
        Theme.text(dc, cx, h * 42 / 100, Gfx.FONT_MEDIUM, "Thinking", Theme.FG);
        // Three dots that light up in turn.
        var r = w * 18 / 1000 + 2;
        var gap = r * 4;
        for (var i = 0; i < 3; i++) {
            var on = (_tick % 3) == i;
            dc.setColor(on ? Theme.CORAL : Theme.SURFACE, Gfx.COLOR_TRANSPARENT);
            dc.fillCircle(cx + (i - 1) * gap, h * 55 / 100, r);
        }
        Theme.text(dc, cx, h * 68 / 100, Gfx.FONT_XTINY, Theme.mmss(Nav.session.askElapsedMs()), Theme.MUTED);
        Theme.text(dc, cx, h * 82 / 100, Gfx.FONT_XTINY, "Back to cancel", Theme.MUTED);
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
            Theme.text(dc, cx, h * 17 / 100, Gfx.FONT_XTINY, "Claude", Theme.CORAL);
        } else {
            Theme.cross(dc, cx, h * 19 / 100, w * 6 / 100, Theme.MUTED);
        }
        Theme.wrapped(dc, cx, h * 46 / 100, w * 80 / 100, h * 40 / 100, Gfx.FONT_SMALL, text, Theme.FG);
        Theme.text(dc, cx, h * 74 / 100, Gfx.FONT_XTINY, ok ? "Full answer in Thoughts" : "Saved in Thoughts", Theme.MUTED);
        Theme.text(dc, cx, h * 85 / 100, Gfx.FONT_XTINY, "Start for home", Theme.MUTED);
    }
}

class AnswerDelegate extends WatchUi.BehaviorDelegate {
    function initialize() { BehaviorDelegate.initialize(); }
    function onSelect() { Nav.session.discard(); return true; }
    function onBack() { Nav.session.discard(); return true; }
    function onTap(evt as WatchUi.ClickEvent) as Lang.Boolean { Nav.session.discard(); return true; }
}
