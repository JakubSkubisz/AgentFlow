// Device pairing: request a code, show it, poll until a human confirms it on
// the server (`scripts/agentflow-admin.sh pair-confirm <code>`), store token.
using Toybox.Application.Storage;
using Toybox.Communications;
using Toybox.Lang;
using Toybox.System;
using Toybox.Timer;

class Pairing {
    const POLL_MS = 3000;
    const MAX_POLLS = 100; // ~5 min, matches server-side pairing TTL

    var code = null;
    hidden var _id = null;
    hidden var _secret = null;
    hidden var _timer = null;
    hidden var _polls = 0;
    hidden var _inFlight = false;

    function start() {
        if (Api.baseUrl().length() == 0) {
            Log.add("Set server URL in app settings");
            return;
        }
        Log.add("Pairing...");
        Api.postJson(
            "/v0/pairing/start",
            { "device_label" => "garmin", "device_model" => System.getDeviceSettings().partNumber },
            method(:onStart)
        );
    }

    function onStart(responseCode as Lang.Number, data as Communications.ContentType or Null) as Void {
        if (responseCode != 200 || !(data instanceof Lang.Dictionary)) {
            Log.add("pair start failed " + responseCode);
            return;
        }
        _id = data["pairing_id"];
        _secret = data["claim_secret"];
        code = data["code"];
        Log.add("CODE: " + code);
        Log.add("Confirm on server");
        _polls = 0;
        _timer = new Timer.Timer();
        _timer.start(method(:poll), POLL_MS, true);
    }

    function poll() as Void {
        if (_inFlight) { return; }
        _polls += 1;
        if (_polls > MAX_POLLS) {
            stop();
            Log.add("Pairing timed out");
            return;
        }
        _inFlight = true;
        Api.postJson("/v0/pairing/claim", { "pairing_id" => _id, "claim_secret" => _secret }, method(:onClaim));
    }

    function onClaim(responseCode as Lang.Number, data as Communications.ContentType or Null) as Void {
        _inFlight = false;
        if (responseCode == 200 && data instanceof Lang.Dictionary) {
            if ("paired".equals(data["status"])) {
                Storage.setValue("token", data["token"]);
                Storage.setValue("device_id", data["device_id"]);
                stop();
                code = null;
                Log.add("Paired OK");
            }
            return; // pending: keep polling
        }
        stop();
        Log.add("pair claim failed " + responseCode);
    }

    function stop() {
        if (_timer != null) {
            _timer.stop();
            _timer = null;
        }
    }
}
