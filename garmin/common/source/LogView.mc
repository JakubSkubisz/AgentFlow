// Minimal dark log view used by both probes (probes are test tools, not the
// product UI — the Phase 1 app gets the real design).
using Toybox.Graphics;
using Toybox.WatchUi;

class LogView extends WatchUi.View {
    var title;

    function initialize(t) {
        View.initialize();
        title = t;
    }

    function onUpdate(dc) {
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_BLACK);
        dc.clear();
        var w = dc.getWidth();
        var h = dc.getHeight();
        var font = Graphics.FONT_XTINY;
        var lh = dc.getFontHeight(font);

        dc.setColor(0x4FC3F7, Graphics.COLOR_TRANSPARENT);
        dc.drawText(w / 2, h / 10, font, title, Graphics.TEXT_JUSTIFY_CENTER);

        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        var top = h / 10 + lh;
        var maxLines = (h - top - h / 10) / lh;
        var lines = Log.lines;
        var first = lines.size() > maxLines ? lines.size() - maxLines : 0;
        for (var i = first; i < lines.size(); i++) {
            dc.drawText(w / 2, top + (i - first) * lh, font, lines[i], Graphics.TEXT_JUSTIFY_CENTER);
        }
    }
}
