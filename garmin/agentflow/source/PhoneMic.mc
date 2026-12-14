// Mic source for watches without Audio.Capture (Track B): the iPhone
// companion records with its microphone. Messages over Communications.transmit:
//   watch -> phone: {"cmd" => "start" | "stop" | "cancel" | "ping", "t" => ms}
//                   {"cmd" => "dest", "d" => "note" | "claude" | "claudeCode" | "mac" | "notion" | "reminder"}  (Review: Save / Ask)
//                   {"cmd" => "redo"}  (Review: Redo, the phone drops the last thought)
//                   {"cmd" => "askCancel"}  (Back while waiting for Claude)
//                   {"cmd" => "approve", "id" => String, "allow" => 0 | 1}  (Claude Code prompt)
//                   {"cmd" => "ping", "open" => 0 | 1}  (Home showing; 1: AgentFlow just opened, ADR 0027)
//                   {"cmd" => "away"}  (AgentFlow closing: the phone buzzes the watch itself, ADR 0027)
//                   {"cmd" => "seen"}  (an answer is on screen: the phone stops keeping it, ADR 0027)
//   phone -> watch: {"type" => "state" | "transcript" | "error", "text" => String}
//                   transcript also carries "cleaned" => 0 | 1 (Phase 2: text was tidied)
//                   and "route" => "Claude" | "Claude Code" | "Type on Mac" | "Notion" (ADR 0021) | "Reminder" (ADR 0026), optional
//                   {"type" => "answer" | "askError", "text" => String, "agent" => String (optional)}
//                   {"type" => "working", "agent" => String, "text" => step, "secs" => Number}  (ADR 0027)
//                   {"type" => "idle"}  (after ping open: nothing running and nothing missed, ADR 0027)
//                   {"type" => "step", "text" => String}  (Claude Code progress)
//                   {"type" => "approval", "id" => String, "text" => String, "secs" => Number,
//                    "risky" => 0|1, "always" => 0|1}  (Phase 5)
// State texts the watch acts on: "recording", "transcribing", "queued" (no signal:
// the capture waits on the phone), "waiting" (with "n" => captures waiting).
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
            return "Phone not connected. Check Bluetooth.";
        }
        return null;
    }

    function start() { _send("start"); }
    function stop() { _send("stop"); }
    function cancel() { _send("cancel"); }

    // Where the reviewed capture goes (ADR 0004). Failures are ignored: the
    // capture is already saved on the phone as a note.
    function choose(dest) {
        Communications.transmit({ "cmd" => "dest", "d" => dest }, null, new QuietListener());
    }

    function redo() {
        Communications.transmit({ "cmd" => "redo" }, null, new QuietListener());
    }

    function cancelAsk() {
        Communications.transmit({ "cmd" => "askCancel" }, null, new QuietListener());
    }

    // ADR 0027: Home is showing (open: AgentFlow just started). The phone answers with what the
    // watch missed: a waiting approval, the task still running, or a result.
    function ping(open) { _note({ "cmd" => "ping", "open" => open ? 1 : 0 }); }

    // ADR 0027: AgentFlow is closing. From now on the phone buzzes the watch itself.
    function away() { _note({ "cmd" => "away" }); }

    // ADR 0027: an answer is on screen, so the phone stops keeping it for later.
    function seen() { _note({ "cmd" => "seen" }); }

    // Simulator-only builds (gallery, tours) never talk to a phone.
    hidden function _note(msg) {
        if (BuildConfig.GALLERY || BuildConfig.TOUR || BuildConfig.AD) { return; }
        Communications.transmit(msg, null, new QuietListener());
    }

    function decide(id, choice, sure) {
        Communications.transmit({ "cmd" => "approve", "id" => id, "allow" => choice, "sure" => sure ? 1 : 0 },
                                null, new QuietListener());
    }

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
            } else if ("queued".equals(text)) {
                _session.onQueued();
            }
            var n = d["n"];
            if (n instanceof Lang.Number) { _session.onWaiting(n); }
        } else if ("transcript".equals(type)) {
            _session.transcriptCleaned = d["cleaned"] == 1;
            var r = d["route"];
            _session.route = r instanceof Lang.String ? r : "";
            _session.onTranscript(text instanceof Lang.String ? text : "");
        } else if ("answer".equals(type)) {
            _session.onAnswer(text instanceof Lang.String ? text : "Answer ready on your phone", _str(d["agent"]));
        } else if ("step".equals(type)) {
            if (text instanceof Lang.String) { _session.onStep(text); }
        } else if ("approval".equals(type)) {
            var id = d["id"];
            var secs = d["secs"];
            if (id instanceof Lang.String) {
                _session.onApproval(id, text instanceof Lang.String ? text : "Run a command",
                                    secs instanceof Lang.Number ? secs : 120,
                                    d["risky"] == 1, d["always"] == 1);
            }
        } else if ("askError".equals(type)) {
            _session.onAskError(text instanceof Lang.String ? text : "Claude couldn't answer.", _str(d["agent"]));
        } else if ("idle".equals(type)) {
            _session.onIdle();
        } else if ("working".equals(type)) {
            var secs = d["secs"];
            _session.onWorking(_str(d["agent"]), text instanceof Lang.String ? text : "",
                               secs instanceof Lang.Number ? secs : 0);
        } else if ("error".equals(type)) {
            _session.onMicError(text instanceof Lang.String ? text : "Phone error");
        }
    }
}

function _str(v) { return v instanceof Lang.String ? v : null; }

class QuietListener extends Communications.ConnectionListener {
    function initialize() { ConnectionListener.initialize(); }
    function onComplete() {}
    function onError() {}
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
