// Mic source for watches without Audio.Capture (Track B): the iPhone
// companion records with its microphone. Messages over Communications.transmit:
//   watch -> phone: {"cmd" => "start" | "stop" | "cancel" | "ping", "t" => ms}
//   phone -> watch: {"type" => "state" | "transcript" | "error", "text" => String}
// State texts the watch acts on: "recording", "transcribing".
using Toybox.Communications;
using Toybox.Lang;
using Toybox.System;

class PhoneMic {
    hidden var _session;

    function initialize(session) {
        _session = session;
        Communications.registerForPhoneAppMessages(method(:onPhoneMessage));
    }

    function name() {
        return "iPhone";
    }

    // null when ready, otherwise a user-facing reason.
    function readyError() {
        if (!System.getDeviceSettings().phoneConnected) {
            return "Phone not connected. Check Bluetooth and Garmin Connect.";
        }
        return null;
    }

    function start() { _send("start"); }
    function stop() { _send("stop"); }
    function cancel() { _send("cancel"); }

    hidden function _send(cmd) {
        Communications.transmit({ "cmd" => cmd, "t" => System.getTimer() }, null, new PhoneMicListener(_session, cmd));
    }

    function onPhoneMessage(msg as Communications.PhoneAppMessage) as Void {
        var d = msg.data;
        if (!(d instanceof Lang.Dictionary)) { return; }
        var type = d["type"];
        var text = d["text"];
        if ("state".equals(type)) {
            if ("recording".equals(text)) {
                _session.onMicStarted();
            } else if ("transcribing".equals(text)) {
                _session.onMicStopped();
            }
        } else if ("transcript".equals(type)) {
            _session.onTranscript(text instanceof Lang.String ? text : "");
        } else if ("error".equals(type)) {
            _session.onMicError(text instanceof Lang.String ? text : "Phone error");
        }
    }
}

class PhoneMicListener extends Communications.ConnectionListener {
    hidden var _session;
    hidden var _cmd;

    function initialize(session, cmd) {
        ConnectionListener.initialize();
        _session = session;
        _cmd = cmd;
    }

    function onComplete() {
    }

    function onError() {
        if (!"cancel".equals(_cmd)) {
            _session.onMicError("Couldn't reach your phone.");
        }
    }
}
