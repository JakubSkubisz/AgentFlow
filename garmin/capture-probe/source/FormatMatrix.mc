// Acceptance criterion A1: record which capture formats the device reports as
// supported, plus available filters, and post them to the backend.
using Toybox.Audio;
using Toybox.Communications;
using Toybox.Lang;

class FormatMatrix {
    function run() {
        if (!((Toybox has :Audio) && (Audio has :Capture))) {
            Log.add("Audio.Capture unsupported");
            return;
        }
        var containers = [Audio.CONTAINER_WAV, Audio.CONTAINER_OGG];
        var codecs = [Audio.CODEC_LPCM, Audio.CODEC_OPUS];
        var freqs = [Audio.FREQ_8_KHZ, Audio.FREQ_11_025_KHZ, Audio.FREQ_12_KHZ, Audio.FREQ_16_KHZ,
                     Audio.FREQ_22_05_KHZ, Audio.FREQ_24_KHZ, Audio.FREQ_32_KHZ, Audio.FREQ_44_1_KHZ];
        var chans = [Audio.CHANNEL_MONO, Audio.CHANNEL_STEREO];
        var supported = [];
        for (var a = 0; a < containers.size(); a++) {
            for (var b = 0; b < codecs.size(); b++) {
                for (var c = 0; c < freqs.size(); c++) {
                    for (var d = 0; d < chans.size(); d++) {
                        var fmt = { :containerFormat => containers[a], :codec => codecs[b],
                                    :frequency => freqs[c], :channels => chans[d] };
                        if (Audio.Capture.isFormatSupported(fmt)) {
                            // container-codec-freqEnum-channelEnum (see docs/GARMIN_COMPATIBILITY.md)
                            supported.add(containers[a] + "-" + codecs[b] + "-" + freqs[c] + "-" + chans[d]);
                        }
                    }
                }
            }
        }
        var filters = Audio.Capture.getSupportedFilters();
        Log.add(supported.size() + " of 64 formats ok");
        Log.add("filters " + filters.size());
        Api.postJson("/v0/diagnostics/report", {
            "kind" => "format_matrix",
            "supported" => supported,
            "filters" => filters,
            "device" => Api.deviceInfo()
        }, method(:onReported));
    }

    function onReported(responseCode as Lang.Number, data as Communications.ContentType or Null) as Void {
        Log.add("report " + responseCode);
    }
}
