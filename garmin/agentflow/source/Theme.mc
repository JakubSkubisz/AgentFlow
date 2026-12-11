// Dark visual language shared by every screen. Layout is relative to the
// screen size so the same code serves 416x416 (FR265/570/970) and smaller.
using Toybox.Attention;
using Toybox.Graphics as Gfx;
using Toybox.Lang;
using Toybox.Math;

module Theme {
    const BG = 0x000000;
    const FG = 0xF1EFE8;
    const MUTED = 0x888780;
    const SURFACE = 0x2C2C2A;
    const CORAL = 0xD85A30;
    const RED = 0xE24B4A;
    const GREEN = 0x3B6D11;
    const GREEN_TEXT = 0x97C459;
    const BLUE = 0x378ADD;
    const AMBER = 0xEF9F27;
    const PURPLE = 0x3C3489;

    const CENTER = Gfx.TEXT_JUSTIFY_CENTER | Gfx.TEXT_JUSTIFY_VCENTER;

    function clear(dc) {
        dc.setColor(FG, BG);
        dc.clear();
    }

    function text(dc, x, y, font, str, color) {
        dc.setColor(color, Gfx.COLOR_TRANSPARENT);
        dc.drawText(x, y, font, str, CENTER);
    }

    // Wraps and truncates text into a box centred on (cx, cy).
    // Wraps str into a w×h box. If it doesn't fit in `font`, drops to
    // FONT_XTINY before truncating (fitTextToArea returns null when the text
    // doesn't fit and truncate is false).
    function wrapped(dc, cx, cy, w, h, font, str, color) {
        var s = Gfx.fitTextToArea(str, font, w, h, false);
        if (s == null) {
            font = Gfx.FONT_XTINY;
            s = Gfx.fitTextToArea(str, font, w, h, true);
        }
        if (s != null) { text(dc, cx, cy, font, s, color); }
    }

    function pill(dc, cx, cy, w, h, fill, label, labelColor) {
        dc.setColor(fill, fill);
        dc.fillRoundedRectangle(cx - w / 2, cy - h / 2, w, h, h / 2);
        text(dc, cx, cy, Gfx.FONT_XTINY, label, labelColor);
    }

    // True when (x, y) lies inside the pill drawn at (cx, cy, w, h), with a
    // generous margin so touch targets are larger than they look.
    function hit(x, y, cx, cy, w, h) {
        var m = 12;
        return x >= cx - w / 2 - m && x <= cx + w / 2 + m && y >= cy - h / 2 - m && y <= cy + h / 2 + m;
    }

    // Small amber marker for screens that show sample data, never real results.
    function previewBadge(dc) {
        var w = dc.getWidth();
        pill(dc, w / 2, dc.getHeight() * 10 / 100, w * 30 / 100, 26, 0x412402, "Preview", AMBER);
    }

    // Microphone glyph built from primitives (no bitmap needed).
    function mic(dc, cx, cy, s, color) {
        dc.setColor(color, Gfx.COLOR_TRANSPARENT);
        var bw = s * 32 / 100;
        var bh = s * 58 / 100;
        dc.fillRoundedRectangle(cx - bw / 2, cy - bh / 2 - s * 14 / 100, bw, bh, bw / 2);
        dc.setPenWidth(Math.ceil(s / 14.0).toNumber());
        // Cradle under the capsule: 180 -> 360 counter-clockwise passes 270 (bottom).
        dc.drawArc(cx, cy - s * 6 / 100, s * 30 / 100, Gfx.ARC_COUNTER_CLOCKWISE, 180, 0);
        dc.drawLine(cx, cy + s * 24 / 100, cx, cy + s * 42 / 100);
        dc.drawLine(cx - s * 16 / 100, cy + s * 42 / 100, cx + s * 16 / 100, cy + s * 42 / 100);
        dc.setPenWidth(1);
    }

    function check(dc, cx, cy, r, color) {
        dc.setColor(color, Gfx.COLOR_TRANSPARENT);
        dc.setPenWidth(Math.ceil(r / 7.0).toNumber());
        dc.drawCircle(cx, cy, r);
        dc.drawLine(cx - r * 45 / 100, cy, cx - r * 10 / 100, cy + r * 35 / 100);
        dc.drawLine(cx - r * 10 / 100, cy + r * 35 / 100, cx + r * 45 / 100, cy - r * 30 / 100);
        dc.setPenWidth(1);
    }

    function cross(dc, cx, cy, r, color) {
        dc.setColor(color, Gfx.COLOR_TRANSPARENT);
        dc.setPenWidth(Math.ceil(r / 7.0).toNumber());
        dc.drawCircle(cx, cy, r);
        dc.drawLine(cx - r * 35 / 100, cy - r * 35 / 100, cx + r * 35 / 100, cy + r * 35 / 100);
        dc.drawLine(cx + r * 35 / 100, cy - r * 35 / 100, cx - r * 35 / 100, cy + r * 35 / 100);
        dc.setPenWidth(1);
    }

    function mmss(ms) {
        var s = ms / 1000;
        return (s / 60).format("%d") + ":" + (s % 60).format("%02d");
    }

    // Short haptic cue. Forerunners run one fixed duty cycle (Attention docs).
    function buzz(ms) {
        if (Attention has :vibrate) {
            Attention.vibrate([new Attention.VibeProfile(60, ms)]);
        }
    }
}
