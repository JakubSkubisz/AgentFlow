// Screens 5-8. PREVIEW ONLY: agents arrive in Phase 3-4. These screens run a
// local, timed sample flow so the layout and controls can be judged. Nothing is
// sent anywhere and every screen carries a "Preview" badge.
using Toybox.Graphics as Gfx;
using Toybox.Lang;
using Toybox.Timer;
using Toybox.WatchUi;

// ---------- 5 Agent selection ----------

class AgentView extends WatchUi.View {
    const AGENTS = ["Claude", "Claude Code", "Type on Mac", "Notion"];
    const SUBS = ["Answers on your phone", "On your Mac", "At your Mac's cursor", "Saves it as a page"];
    var sel = 0;
    var cx = 0;
    var rowY = [0, 0, 0, 0];
    var rowW = 0;
    const ROW_H = 56;

    function initialize() { View.initialize(); }

    function onUpdate(dc) {
        var w = dc.getWidth();
        var h = dc.getHeight();
        cx = w / 2;
        rowW = w * 74 / 100;
        rowY = [h * 32 / 100, h * 47 / 100, h * 62 / 100, h * 77 / 100];
        Theme.clear(dc);
        Theme.text(dc, cx, h * 21 / 100, Gfx.FONT_XTINY, "Send to", Theme.MUTED);
        for (var i = 0; i < AGENTS.size(); i++) {
            var on = i == sel;
            dc.setColor(on ? Theme.PURPLE : Theme.SURFACE, on ? Theme.PURPLE : Theme.SURFACE);
            dc.fillRoundedRectangle(cx - rowW / 2, rowY[i] - ROW_H / 2, rowW, ROW_H, 16);
            Theme.text(dc, cx, rowY[i] - 11, Gfx.FONT_TINY, AGENTS[i], on ? 0xEEEDFE : Theme.FG);
            Theme.text(dc, cx, rowY[i] + 15, Gfx.FONT_XTINY, SUBS[i], on ? 0xCECBF6 : Theme.MUTED);
        }
        Theme.text(dc, cx, h * 90 / 100, Gfx.FONT_XTINY, "Start to choose", Theme.MUTED);
    }
}

class AgentDelegate extends WatchUi.BehaviorDelegate {
    hidden var _v;
    function initialize(v) { BehaviorDelegate.initialize(); _v = v; }

    function onNextPage() { _v.sel = (_v.sel + 1) % _v.AGENTS.size(); WatchUi.requestUpdate(); return true; }
    function onPreviousPage() { _v.sel = (_v.sel + _v.AGENTS.size() - 1) % _v.AGENTS.size(); WatchUi.requestUpdate(); return true; }
    function onSelect() { Nav.ask(_v.AGENTS[_v.sel]); return true; }
    function onBack() { Nav.review(); return true; }

    function onTap(evt as WatchUi.ClickEvent) as Lang.Boolean {
        var p = evt.getCoordinates();
        for (var i = 0; i < _v.AGENTS.size(); i++) {
            if (Theme.hit(p[0], p[1], _v.cx, _v.rowY[i], _v.rowW, _v.ROW_H)) {
                Nav.ask(_v.AGENTS[i]);
                return true;
            }
        }
        return true;
    }
}

// ---------- 6 Task status ----------

class TaskView extends WatchUi.View {
    var agent;
    var resumed;
    hidden var _timer = null;
    hidden var _t = 0;          // seconds since shown
    hidden var _status = "Queued";
    hidden var _step = "Waiting to start";
    hidden var _pct = 0;

    function initialize(agentName, resumedAfterApproval) {
        View.initialize();
        agent = agentName;
        resumed = resumedAfterApproval;
    }

    function onShow() {
        _timer = new Timer.Timer();
        _timer.start(method(:onTick), 1000, true);
    }

    function onHide() { stop(); }

    function stop() {
        if (_timer != null) { _timer.stop(); _timer = null; }
    }

    function onTick() as Void {
        _t += 1;
        if (resumed) {
            if (_t == 1) { _status = "Running"; _step = "Running tests"; _pct = 80; }
            if (_t >= 3) { stop(); Nav.done("Tests pass · 12 files", true); return; }
        } else {
            if (_t == 1) { _status = "Running"; _step = "Reading the request"; _pct = 20; }
            if (_t == 3) { _step = "Working on it"; _pct = 55; }
            if (_t >= 5) {
                stop();
                if (agent.equals("Claude Code")) {
                    Nav.approval(agent);
                } else {
                    Nav.done("Answer ready on your phone", true);
                }
                return;
            }
        }
        WatchUi.requestUpdate();
    }

    function onUpdate(dc) {
        var w = dc.getWidth();
        var h = dc.getHeight();
        var cx = w / 2;
        Theme.clear(dc);
        Theme.previewBadge(dc);
        Theme.text(dc, cx, h * 26 / 100, Gfx.FONT_XTINY, agent, Theme.MUTED);
        Theme.text(dc, cx, h * 40 / 100, Gfx.FONT_MEDIUM, _status, Theme.FG);
        Theme.text(dc, cx, h * 52 / 100, Gfx.FONT_XTINY, _step, Theme.MUTED);
        var bw = w * 50 / 100;
        dc.setColor(Theme.SURFACE, Theme.SURFACE);
        dc.fillRoundedRectangle(cx - bw / 2, h * 61 / 100, bw, 10, 5);
        if (_pct > 0) {
            dc.setColor(Theme.BLUE, Theme.BLUE);
            dc.fillRoundedRectangle(cx - bw / 2, h * 61 / 100, bw * _pct / 100, 10, 5);
        }
        Theme.text(dc, cx, h * 74 / 100, Gfx.FONT_XTINY, Theme.mmss(_t * 1000), Theme.MUTED);
        Theme.text(dc, cx, h * 85 / 100, Gfx.FONT_XTINY, "Back to cancel", Theme.MUTED);
    }
}

class TaskDelegate extends WatchUi.BehaviorDelegate {
    hidden var _v;
    function initialize(v) { BehaviorDelegate.initialize(); _v = v; }
    function onSelect() { return true; }
    function onBack() { _v.stop(); Nav.done("Task cancelled", false); return true; }
}

// ---------- 7 Permission approval ----------

class ApprovalView extends WatchUi.View {
    const EXPIRY_S = 300;
    var agent;
    var armed = false;          // Allow needs a second press to confirm
    var allowX = 0;
    var denyX = 0;
    var btnY = 0;
    var btnW = 0;
    const BTN_H = 44;
    hidden var _timer = null;
    hidden var _left = EXPIRY_S;
    hidden var _armedAt = 0;

    function initialize(agentName) {
        View.initialize();
        agent = agentName;
    }

    function onShow() {
        _timer = new Timer.Timer();
        _timer.start(method(:onTick), 1000, true);
        Haptics.play(Haptics.APPROVAL);
    }

    function onHide() { stop(); }

    function stop() {
        if (_timer != null) { _timer.stop(); _timer = null; }
    }

    function onTick() as Void {
        _left -= 1;
        if (armed && _left <= _armedAt - 3) { armed = false; }
        if (_left <= 0) { stop(); Nav.done("Approval expired", false); return; }
        WatchUi.requestUpdate();
    }

    // First press arms, second press within 3 s allows.
    function allow() {
        if (!armed) {
            armed = true;
            _armedAt = _left;
            WatchUi.requestUpdate();
            return;
        }
        stop();
        Nav.task(agent, true);
    }

    function deny() {
        stop();
        Nav.done("Denied. Task stopped", false);
    }

    function onUpdate(dc) {
        var w = dc.getWidth();
        var h = dc.getHeight();
        var cx = w / 2;
        btnW = w * 30 / 100;
        btnY = h * 72 / 100;
        allowX = cx - btnW / 2 - 6;
        denyX = cx + btnW / 2 + 6;
        Theme.clear(dc);
        Theme.previewBadge(dc);
        Theme.text(dc, cx, h * 25 / 100, Gfx.FONT_XTINY, agent + " asks", Theme.AMBER);
        Theme.wrapped(dc, cx, h * 41 / 100, w * 70 / 100, h * 18 / 100, Gfx.FONT_SMALL, "Run npm test?", Theme.FG);
        Theme.text(dc, cx, h * 56 / 100, Gfx.FONT_XTINY, "Expires in " + Theme.mmss(_left * 1000), Theme.MUTED);
        Theme.pill(dc, allowX, btnY, btnW, BTN_H, armed ? 0x97C459 : Theme.GREEN, armed ? "Confirm" : "Allow", armed ? 0x173404 : 0xEAF3DE);
        Theme.pill(dc, denyX, btnY, btnW, BTN_H, 0xA32D2D, "Deny", 0xFCEBEB);
        Theme.text(dc, cx, h * 84 / 100, Gfx.FONT_XTINY, armed ? "Press start again" : "Back denies", Theme.MUTED);
    }
}

class ApprovalDelegate extends WatchUi.BehaviorDelegate {
    hidden var _v;
    function initialize(v) { BehaviorDelegate.initialize(); _v = v; }

    function onSelect() { _v.allow(); return true; }
    function onBack() { _v.deny(); return true; }

    function onTap(evt as WatchUi.ClickEvent) as Lang.Boolean {
        var p = evt.getCoordinates();
        if (Theme.hit(p[0], p[1], _v.allowX, _v.btnY, _v.btnW, _v.BTN_H)) {
            _v.allow();
        } else if (Theme.hit(p[0], p[1], _v.denyX, _v.btnY, _v.btnW, _v.BTN_H)) {
            _v.deny();
        }
        return true;
    }
}

// ---------- 8 Task completion ----------

class DoneView extends WatchUi.View {
    var summary;
    var ok;

    function initialize(s, success) {
        View.initialize();
        summary = s;
        ok = success;
    }

    function onShow() { Haptics.play(ok ? Haptics.DONE : Haptics.ERROR); }

    function onUpdate(dc) {
        var w = dc.getWidth();
        var h = dc.getHeight();
        var cx = w / 2;
        Theme.clear(dc);
        Theme.previewBadge(dc);
        if (ok) {
            Theme.check(dc, cx, h * 34 / 100, w * 10 / 100, Theme.GREEN_TEXT);
        } else {
            Theme.cross(dc, cx, h * 34 / 100, w * 10 / 100, Theme.MUTED);
        }
        Theme.text(dc, cx, h * 52 / 100, Gfx.FONT_MEDIUM, ok ? "Done" : "Stopped", Theme.FG);
        Theme.wrapped(dc, cx, h * 62 / 100, w * 76 / 100, h * 9 / 100, Gfx.FONT_XTINY, summary, Theme.MUTED);
        Theme.text(dc, cx, h * 73 / 100, Gfx.FONT_XTINY, "Sample only. Nothing sent.", Theme.AMBER);
        Theme.text(dc, cx, h * 84 / 100, Gfx.FONT_XTINY, "Start for home", Theme.MUTED);
    }
}

class DoneDelegate extends WatchUi.BehaviorDelegate {
    function initialize(v) { BehaviorDelegate.initialize(); }
    function onSelect() { Nav.session.discard(); return true; }
    function onBack() { Nav.session.discard(); return true; }
    function onTap(evt as WatchUi.ClickEvent) as Lang.Boolean { Nav.session.discard(); return true; }
}
