// Transport benchmark — SYNTHETIC bytes, not audio. Measures how large a binary
// request body survives watch -> Garmin Connect (iPhone) -> HTTPS -> backend,
// with latency, error codes and memory. Results are posted to
// /v0/diagnostics/report as Phase 0 evidence.
using Toybox.Communications;
using Toybox.Lang;
using Toybox.StringUtil;
using Toybox.System;

class Benchmark {
    const SIZES = [1024, 4096, 8192, 16384, 32768, 65536];
    const REPS = 20;

    hidden var _mode;          // "raw" | "b64"
    hidden var _sizeIdx = 0;
    hidden var _rep = 0;
    hidden var _t0 = 0;
    hidden var _results = [];  // one Dictionary per size
    hidden var _cur = null;
    var running = false;

    function initialize(mode) {
        _mode = mode;
    }

    function start() {
        if (!Api.isPaired()) { Log.add("Pair first"); return; }
        running = true;
        _sizeIdx = 0;
        _rep = 0;
        _results = [];
        Log.clear();
        Log.add("bench " + _mode + " x" + REPS);
        _newSize();
        _next();
    }

    hidden function _newSize() {
        _cur = {
            "size" => SIZES[_sizeIdx], "ok" => 0, "fail" => 0, "codes" => {},
            "ms_total" => 0, "ms_max" => 0, "mem_peak" => 0
        };
    }

    // Build the payload by doubling a small pattern with native ByteArray ops.
    // A byte-by-byte loop of 16 KB tripped the watchdog on the FR265.
    hidden function _payload(n) {
        var b = new [251]b;
        for (var i = 0; i < 251; i++) { b[i] = i; }
        while (b.size() < n) {
            b.addAll(b);
        }
        return b.slice(0, n);
    }

    hidden function _next() {
        var size = SIZES[_sizeIdx];
        var bytes = _payload(size);
        var mem = System.getSystemStats().usedMemory;
        if (mem > _cur["mem_peak"]) { _cur["mem_peak"] = mem; }
        _t0 = System.getTimer();
        if (_mode.equals("raw")) {
            Api.sendBytes(Communications.HTTP_REQUEST_METHOD_POST, "/v0/diagnostics/echo", bytes, null, method(:onResponse));
        } else {
            var s = StringUtil.convertEncodedString(bytes, {
                :fromRepresentation => StringUtil.REPRESENTATION_BYTE_ARRAY,
                :toRepresentation => StringUtil.REPRESENTATION_STRING_BASE64
            });
            bytes = null;
            Api.postJson("/v0/diagnostics/echo-b64", { "data" => s }, method(:onResponse));
        }
    }

    function onResponse(responseCode as Lang.Number, data as Communications.ContentType or Null) as Void {
        var ms = System.getTimer() - _t0;
        var size = SIZES[_sizeIdx];
        var good = responseCode == 200 && data instanceof Lang.Dictionary && data["received_bytes"] == size;
        if (good) {
            _cur["ok"] += 1;
            _cur["ms_total"] += ms;
            if (ms > _cur["ms_max"]) { _cur["ms_max"] = ms; }
        } else {
            _cur["fail"] += 1;
            var k = responseCode.toString();
            var codes = _cur["codes"];
            codes[k] = codes.hasKey(k) ? codes[k] + 1 : 1;
        }
        _rep += 1;
        if (_rep < REPS) { _next(); return; }

        var avg = _cur["ok"] > 0 ? _cur["ms_total"] / _cur["ok"] : -1;
        Log.add((size / 1024) + "KB ok " + _cur["ok"] + "/" + REPS + " avg " + avg + "ms");
        _results.add(_cur);
        _rep = 0;
        _sizeIdx += 1;
        // Stop escalating once a size fails completely.
        if (_sizeIdx < SIZES.size() && _cur["ok"] > 0) {
            _newSize();
            _next();
        } else {
            _finish();
        }
    }

    hidden function _finish() {
        running = false;
        Log.add("bench done, reporting");
        var report = {
            "kind" => "transport_bench",
            "mode" => _mode,
            "reps" => REPS,
            "results" => _results,
            "device" => Api.deviceInfo(),
            "mem_total" => System.getSystemStats().totalMemory,
            "note" => "synthetic bytes; transport-only validation"
        };
        Api.postJson("/v0/diagnostics/report", report, method(:onReported));
    }

    function onReported(responseCode as Lang.Number, data as Communications.ContentType or Null) as Void {
        Log.add("report " + responseCode);
    }
}
