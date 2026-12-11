// Track A: native microphone capture (Toybox.Audio.Capture, API 6.0.3,
// permission AudioInput) with bounded upload to the backend.
//
// Everything here follows the documented API, but defaults, window semantics,
// onData cadence and stop()/onComplete ordering are NOT documented. Logging and
// client_meta exist so the first hardware run tells us what really happens.
// Simulator results do not count as validation.
using Toybox.Application.Properties;
using Toybox.Attention;
using Toybox.Audio;
using Toybox.Communications;
using Toybox.Lang;
using Toybox.System;
using Toybox.Timer;
using Toybox.WatchUi;

class Recorder {
    const MAX_QUEUE = 8;          // pending chunks before we stop (back-pressure)
    const MAX_RETRIES = 2;        // per chunk; no unbounded retries
    const MAX_SECONDS = 30;       // Phase 0 clips are short
    const MAX_SINGLE_BYTES = 60000;

    var state = :idle;            // :idle :creating :recording :draining :completing
    var elapsed = 0;

    hidden var _recId;
    hidden var _seq;
    hidden var _queue;
    hidden var _inFlight;
    hidden var _retries;
    hidden var _totalBytes;
    hidden var _onDataCount;
    hidden var _minChunk;
    hidden var _maxChunk;
    hidden var _memPeak;
    hidden var _t0;
    hidden var _tStop;
    hidden var _captureDone;
    hidden var _completeFired;
    hidden var _single;
    hidden var _singleBuf;
    hidden var _fmtIdx;
    hidden var _window;
    hidden var _appliedWindow;
    hidden var _nrec;
    hidden var _timer;
    hidden var _fallback;

    function supported() {
        return (Toybox has :Audio) && (Audio has :Capture);
    }

    function format() {
        if (_fmtIdx == 1) {
            return { :containerFormat => Audio.CONTAINER_WAV, :codec => Audio.CODEC_LPCM,
                     :frequency => Audio.FREQ_16_KHZ, :channels => Audio.CHANNEL_MONO };
        }
        return { :containerFormat => Audio.CONTAINER_OGG, :codec => Audio.CODEC_OPUS,
                 :frequency => Audio.FREQ_16_KHZ, :channels => Audio.CHANNEL_MONO };
    }

    function toggle() {
        if (state == :idle) { start(); }
        else if (state == :recording) { stop(); }
    }

    function start() {
        if (!supported()) { Log.add("Audio.Capture unsupported"); return; }
        if (!Api.isPaired()) { Log.add("Pair first"); return; }

        _fmtIdx = Properties.getValue("audioFormat");
        _window = Properties.getValue("windowSize");
        _single = Properties.getValue("uploadMode") == 1;
        _nrec = Properties.getValue("nrec");
        if (!Audio.Capture.isFormatSupported(format())) {
            Log.add("format " + _fmtIdx + " unsupported");
            return;
        }
        _seq = 0; _queue = []; _inFlight = false; _retries = 0; _totalBytes = 0;
        _onDataCount = 0; _minChunk = -1; _maxChunk = 0; _memPeak = 0; elapsed = 0;
        _captureDone = false; _completeFired = false; _singleBuf = null; _recId = null;

        state = :creating;
        Log.clear();
        Log.add("creating session");
        var isWav = _fmtIdx == 1;
        var h = Api.authHeaders(Communications.REQUEST_CONTENT_TYPE_JSON);
        h["Idempotency-Key"] = Api.randomKey();
        Communications.makeWebRequest(
            Api.baseUrl() + "/v0/recordings",
            {
                "source" => "watch",
                "container" => isWav ? "wav" : "ogg",
                "codec" => isWav ? "lpcm" : "opus",
                "sample_rate" => 16000,
                "channels" => 1
            },
            {
                :method => Communications.HTTP_REQUEST_METHOD_POST,
                :headers => h,
                :responseType => Communications.HTTP_RESPONSE_CONTENT_TYPE_JSON
            },
            method(:onCreated)
        );
    }

    function onCreated(responseCode as Lang.Number, data as Communications.ContentType or Null) as Void {
        if (responseCode != 200 || !(data instanceof Lang.Dictionary)) {
            Log.add("create failed " + responseCode);
            state = :idle;
            return;
        }
        _recId = data["id"];
        var settings = {
            :format => format(),
            :windowSize => _window,
            :windowFilledBehavior => Audio.Capture.WINDOW_FILLED_CONTINUE
        };
        if (_nrec) { settings[:filters] = [Audio.Capture.FILTER_NREC]; }
        try {
            var applied = Audio.Capture.initializeAudioCapture(self, settings);
            _appliedWindow = applied[:windowSize];
            Log.add("window " + _appliedWindow);
            Audio.Capture.start();
        } catch (e instanceof Audio.Capture.InitializationFailedException) {
            Log.add("init failed err=" + e.getError());
            state = :idle;
            return;
        } catch (e instanceof Lang.Exception) {
            Log.add("init: " + e.getErrorMessage());
            state = :idle;
            return;
        }
        _t0 = System.getTimer();
        state = :recording;
        _vibe();
        _timer = new Timer.Timer();
        _timer.start(method(:tick), 1000, true);
        Log.add("REC  (SELECT to stop)");
    }

    function tick() as Void {
        elapsed += 1;
        if (elapsed >= MAX_SECONDS) { stop(); }
        WatchUi.requestUpdate();
    }

    function stop() {
        if (state != :recording) { return; }
        state = :draining;
        _tStop = System.getTimer();
        if (_timer != null) { _timer.stop(); _timer = null; }
        Audio.Capture.stop();
        _vibe();
        Log.add("stopped " + ((_tStop - _t0) / 100) / 10.0 + "s");
        // If onComplete never arrives, finish anyway and record that fact.
        _fallback = new Timer.Timer();
        _fallback.start(method(:onCompleteTimeout), 3000, false);
    }

    // ---- Audio.Capture.Callbacks ----
    function onData(audioData as Lang.ByteArray) as Void {
        _onDataCount += 1;
        var n = audioData.size();
        _totalBytes += n;
        if (_minChunk < 0 || n < _minChunk) { _minChunk = n; }
        if (n > _maxChunk) { _maxChunk = n; }
        var mem = System.getSystemStats().usedMemory;
        if (mem > _memPeak) { _memPeak = mem; }

        if (_single) {
            _singleBuf = _singleBuf == null ? audioData : _singleBuf.addAll(audioData);
            if (_totalBytes > MAX_SINGLE_BYTES) { Log.add("single cap hit"); stop(); }
            return;
        }
        _queue.add([_seq, audioData]);
        _seq += 1;
        if (_queue.size() > MAX_QUEUE) {
            Log.add("backpressure: stop");
            stop();
        }
        _pump();
    }

    function onError(error as Audio.Capture.Error) as Void {
        Log.add("capture error " + error);
        if (error == Audio.Capture.CAPTURE_ERR_BACKGROUNDED) { Log.add("(backgrounded)"); }
        if (_timer != null) { _timer.stop(); _timer = null; }
        _report({ "kind" => "capture_error", "error" => error, "recording_id" => _recId });
        state = :idle;
    }

    function onComplete() as Void {
        _completeFired = true;
        _captureFinished();
    }
    // ---------------------------------

    function onCompleteTimeout() as Void {
        if (!_captureDone) {
            Log.add("no onComplete after 3s");
            _captureFinished();
        }
    }

    hidden function _captureFinished() {
        if (_captureDone) { return; }
        _captureDone = true;
        if (_fallback != null) { _fallback.stop(); _fallback = null; }
        if (_single && _singleBuf != null) {
            _queue = [[0, _singleBuf]];
            _singleBuf = null;
            _seq = 1;
        }
        _pump();
        _maybeComplete();
    }

    hidden function _pump() {
        if (_inFlight || _queue.size() == 0) { return; }
        var item = _queue[0];
        _inFlight = true;
        Api.sendBytes(Communications.HTTP_REQUEST_METHOD_PUT,
            "/v0/recordings/" + _recId + "/chunks/" + item[0], item[1], null, method(:onChunk));
    }

    function onChunk(responseCode as Lang.Number, data as Communications.ContentType or Null) as Void {
        _inFlight = false;
        if (responseCode == 200) {
            _queue = _queue.slice(1, null);
            _retries = 0;
        } else {
            _retries += 1;
            Log.add("chunk " + responseCode + " try " + _retries);
            if (_retries > MAX_RETRIES) {
                if (state == :recording) { stop(); }
                _queue = [];
                state = :idle;
                _report({ "kind" => "upload_failed", "code" => responseCode, "recording_id" => _recId });
                return;
            }
        }
        _pump();
        _maybeComplete();
    }

    hidden function _maybeComplete() {
        if (state != :draining || !_captureDone || _inFlight || _queue.size() > 0) { return; }
        if (_totalBytes == 0) {
            Log.add("no audio bytes received");
            state = :idle;
            _report({ "kind" => "no_audio", "recording_id" => _recId, "on_complete" => _completeFired });
            return;
        }
        state = :completing;
        Log.add("transcribing " + _totalBytes + "B");
        Api.postJson("/v0/recordings/" + _recId + "/complete", {
            "chunk_count" => _seq,
            "total_bytes" => _totalBytes,
            "client_duration_s" => (_tStop - _t0) / 1000.0,
            "client_meta" => _meta()
        }, method(:onCompleted));
    }

    function onCompleted(responseCode as Lang.Number, data as Communications.ContentType or Null) as Void {
        var latency = System.getTimer() - _tStop;
        state = :idle;
        if (responseCode == 200 && data instanceof Lang.Dictionary) {
            Log.add("stop->text " + latency + "ms");
            Log.add("" + data["transcript"]);
        } else {
            Log.add("complete failed " + responseCode);
        }
        _report({ "kind" => "capture_run", "recording_id" => _recId, "code" => responseCode,
                  "stop_to_transcript_ms" => latency });
    }

    hidden function _meta() {
        return {
            "format_idx" => _fmtIdx, "window_req" => _window, "window_applied" => _appliedWindow,
            "nrec" => _nrec, "mode" => _single ? "single" : "chunked",
            "on_data_count" => _onDataCount, "chunk_min" => _minChunk, "chunk_max" => _maxChunk,
            "mem_peak" => _memPeak, "mem_total" => System.getSystemStats().totalMemory,
            "on_complete_fired" => _completeFired, "device" => Api.deviceInfo()
        };
    }

    hidden function _report(payload) {
        Api.postJson("/v0/diagnostics/report", payload, method(:onReported));
    }

    function onReported(responseCode as Lang.Number, data as Communications.ContentType or Null) as Void {
        System.println("report " + responseCode);
    }

    hidden function _vibe() {
        if (Attention has :vibrate) {
            Attention.vibrate([new Attention.VibeProfile(60, 150)]);
        }
    }

    function abort() {
        if (state == :recording) {
            if (_timer != null) { _timer.stop(); _timer = null; }
            Audio.Capture.stop();
        }
        state = :idle;
    }
}
