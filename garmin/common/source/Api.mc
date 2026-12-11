// Backend request helpers. Server URL comes from app settings (set in the
// Garmin Connect phone app); the device token comes from Storage after pairing.
// No secrets are compiled into the binary.
using Toybox.Application.Properties;
using Toybox.Application.Storage;
using Toybox.Communications;
using Toybox.Lang;
using Toybox.Math;
using Toybox.System;

module Api {
    function baseUrl() {
        var url = Properties.getValue("serverUrl");
        // Sideloaded builds may not get settings from Garmin Connect; fall back
        // to the URL baked in at build time (scripts/build-watch.sh).
        if (url == null || !(url instanceof Lang.String) || url.length() == 0) {
            url = BuildConfig.DEFAULT_SERVER_URL;
        }
        // Strip trailing slash
        if (url.length() > 0 && url.substring(url.length() - 1, url.length()).equals("/")) {
            url = url.substring(0, url.length() - 1);
        }
        return url;
    }

    function token() {
        return Storage.getValue("token");
    }

    function isPaired() {
        return token() != null;
    }

    function authHeaders(contentType) {
        var h = { "Content-Type" => contentType };
        var t = token();
        if (t != null) {
            h["Authorization"] = "Bearer " + t;
        }
        return h;
    }

    // JSON body built from a Dictionary.
    function postJson(path, params, callback) {
        Communications.makeWebRequest(
            baseUrl() + path,
            params,
            {
                :method => Communications.HTTP_REQUEST_METHOD_POST,
                :headers => authHeaders(Communications.REQUEST_CONTENT_TYPE_JSON),
                :responseType => Communications.HTTP_RESPONSE_CONTENT_TYPE_JSON
            },
            callback
        );
    }

    // Raw binary body. Relies on `:body as ByteArray` (documented in the
    // makeWebRequest signature) plus a string Content-Type header.
    // UNVERIFIED on hardware — this is exactly what Phase 0 measures.
    function sendBytes(method, path, bytes, extraHeaders, callback) {
        var h = authHeaders("application/octet-stream");
        if (extraHeaders != null) {
            var keys = extraHeaders.keys();
            for (var i = 0; i < keys.size(); i++) {
                h[keys[i]] = extraHeaders[keys[i]];
            }
        }
        Communications.makeWebRequest(
            baseUrl() + path,
            null,
            {
                :method => method,
                :headers => h,
                :body => bytes,
                :responseType => Communications.HTTP_RESPONSE_CONTENT_TYPE_JSON
            },
            callback
        );
    }

    function randomKey() {
        return System.getTimer().format("%x") + Math.rand().format("%x") + Math.rand().format("%x");
    }

    function deviceInfo() {
        var ds = System.getDeviceSettings();
        return {
            "part_number" => ds.partNumber,
            "firmware" => ds.firmwareVersion,
            "monkey_version" => ds.monkeyVersion
        };
    }

    function memInfo() {
        var s = System.getSystemStats();
        return { "used" => s.usedMemory, "total" => s.totalMemory };
    }
}
