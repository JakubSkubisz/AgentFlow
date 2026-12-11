// On-screen + console log shared by the probe apps.
// System.println output is written on-device to GARMIN/APPS/LOGS/<APP>.TXT
// when that file exists (create it empty before sideloading).
using Toybox.System;
using Toybox.WatchUi;

module Log {
    const MAX_LINES = 14;
    var lines = [];

    function add(msg) {
        System.println(msg);
        lines.add(msg);
        if (lines.size() > MAX_LINES) {
            lines = lines.slice(lines.size() - MAX_LINES, null);
        }
        WatchUi.requestUpdate();
    }

    function clear() {
        lines = [];
        WatchUi.requestUpdate();
    }
}
