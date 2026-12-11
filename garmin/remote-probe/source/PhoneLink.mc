// Track B: the watch is a push-to-talk remote; the iPhone companion app
// (ios/CompanionProbe) records with the phone mic, uploads, and sends the
// transcript back. Message schema (Dictionary over transmit()):
//   watch -> phone: {"cmd"=>"start"|"stop"|"ping", "t"=>ms}
//   phone -> watch: {"type"=>"state"|"transcript"|"error", "text"=>String, ...}
using Toybox.Communications;
using Toybox.Lang;
using Toybox.System;

class PhoneLink {
    var recording = false;
    hidden var _stopAt = 0;

    function initialize() {
        Communications.registerForPhoneAppMessages(method(:onPhoneMessage));
    }

    function toggle() {
        if (recording) {
            _send("stop");
            recording = false;
            _stopAt = System.getTimer();
            Log.add("PTT stop");
        } else {
            _send("start");
            recording = true;
            Log.add("PTT start (phone mic)");
        }
    }

    function ping() {
        _send("ping");
    }

    hidden function _send(cmd) {
        Communications.transmit({ "cmd" => cmd, "t" => System.getTimer() }, null, new PhoneSendListener(cmd));
    }

    function onPhoneMessage(msg as Communications.PhoneAppMessage) as Void {
        var d = msg.data;
        if (!(d instanceof Lang.Dictionary)) {
            Log.add("phone: unexpected msg");
            return;
        }
        var type = d["type"];
        if ("transcript".equals(type)) {
            var rtt = _stopAt > 0 ? System.getTimer() - _stopAt : -1;
            Log.add("RTT " + rtt + "ms");
            Log.add("" + d["text"]);
        } else if ("state".equals(type)) {
            Log.add("phone: " + d["text"]);
        } else if ("error".equals(type)) {
            recording = false;
            Log.add("phone err: " + d["text"]);
        }
    }
}

class PhoneSendListener extends Communications.ConnectionListener {
    hidden var _cmd;

    function initialize(cmd) {
        ConnectionListener.initialize();
        _cmd = cmd;
    }

    function onComplete() {
        System.println("transmit ok: " + _cmd);
    }

    function onError() {
        Log.add("transmit failed: " + _cmd);
    }
}
