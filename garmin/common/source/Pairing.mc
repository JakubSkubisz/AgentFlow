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
    var status = "";
    var paired = false;
    var listener = null;   // optional Lang.Method, called on every status change
    hidden var _id = null;
    hidden var _secret = null;
    hidden var _timer = null;
    hidden var _polls = 0;
    hidden var _inFlight = false;

    function start() {
        if (Api.baseUrl().length() == 0) {
            _note("Set server URL in app settings");
            return;
        }
        _note("Pairing...");
        Api.postJson(
            "/v0/pairing/start",
            { "device_label" => "garmin", "device_model" => System.getDeviceSettings().partNumber },
            method(:onStart)
        );
    }

    function onStart(responseCode as Lang.Number, data as Communications.ContentType or Null) as Void {
        if (responseCode != 200 || !(data instanceof Lang.Dictionary)) {
            _note("pair start failed " + responseCode);
            return;
        }
        _id = data["pairing_id"];
        _secret = data["claim_secret"];
        code = data["code"];
        _note("CODE: " + code);
        _polls = 0;
        _timer = new Timer.Timer();
        _timer.start(method(:poll), POLL_MS, true);
    }

    function poll() as Void {
        if (_inFlight) { return; }
        _polls += 1;
        if (_polls > MAX_POLLS) {
            stop();
            _note("Pairing timed out");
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
                paired = true;
                _note("Paired");
            }
            return; // pending: keep polling
        }
        stop();
        _note("pair claim failed " + responseCode);
    }

    // Log for the probes, plus a status field and callback for product UIs.
    hidden function _note(msg) {
        status = msg;
        Log.add(msg);
        if (listener != null) { listener.invoke(); }
    }

    function stop() {
        if (_timer != null) {
            _timer.stop();
            _timer = null;
        }
    }
}
