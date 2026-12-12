// Haptic vocabulary (ROADMAP idea #3): each event has its own buzz, so the user
// can tell what happened without looking.
//
// Forerunners run every vibration at one fixed duty cycle ("Forerunner devices do
// not support vibration patterns", Toybox.Attention.vibrate docs), so cues differ
// only by the number and length of pulses. Each pulse is its own vibrate() call,
// spaced by a Timer, rather than one VibeProfile list with 0-duty gaps: on a
// fixed-duty device a 0-duty "gap" may still vibrate.
// Respects the watch's own vibration setting (DeviceSettings.vibrateOn).
using Toybox.Attention;
using Toybox.System;
using Toybox.Timer;

module Haptics {
    // Pulse lengths and gaps in ms: [on, off, on, off, ..., on].
    const LISTENING = [100];                       // mic is live, start talking
    const READY = [90, 150, 90];                   // transcript is ready to review
    const APPROVAL = [120, 150, 120, 150, 120];    // an agent needs your decision
    const SAVED = [100];                           // kept in Thoughts
    const DONE = [450];                            // task finished
    const ERROR = [300, 180, 300];                 // something went wrong

    var _player = null;

    function play(pattern) {
        if (!(Attention has :vibrate)) { return; }
        var ds = System.getDeviceSettings();
        if ((ds has :vibrateOn) && !ds.vibrateOn) { return; }
        if (_player == null) { _player = new HapticPlayer(); }
        _player.play(pattern);
    }
}

// One reusable Timer; a new cue replaces one still playing.
class HapticPlayer {
    hidden var _timer;
    hidden var _seq = null;
    hidden var _i = 0;

    function initialize() { _timer = new Timer.Timer(); }

    function play(seq) {
        _timer.stop();
        _seq = seq;
        _i = 0;
        step();
    }

    function step() as Void {
        if (_seq == null || _i >= _seq.size()) { _seq = null; return; }
        var on = _seq[_i];
        Attention.vibrate([new Attention.VibeProfile(100, on)]);
        var next = _i + 2;
        if (next < _seq.size()) {
            var wait = on + _seq[_i + 1];
            _i = next;
            _timer.start(method(:step), wait, false);
        } else {
            _seq = null;
        }
    }
}
