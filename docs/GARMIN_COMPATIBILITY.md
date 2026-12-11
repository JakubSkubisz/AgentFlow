# Garmin compatibility

Sources (read 2026-12-10): Connect IQ API docs for
[Audio](https://developer.garmin.com/connect-iq/api-docs/Toybox/Audio.html),
[Audio.Capture](https://developer.garmin.com/connect-iq/api-docs/Toybox/Audio/Capture.html),
[Communications](https://developer.garmin.com/connect-iq/api-docs/Toybox/Communications.html),
[Background](https://developer.garmin.com/connect-iq/api-docs/Toybox/Background.html),
[Manifest & Permissions](https://developer.garmin.com/connect-iq/articles/core-topics/Manifest_and_Permissions.html).
SDK: Connect IQ 9.3.1 (2026-12-08).

## Audio capture support
`Toybox.Audio` / `Audio.Capture` since API **6.0.3**, permission **`AudioInput`**
(watch-app and audio content provider). Devices listed for the Audio module:

Approach S72 · D2 Mach 2 / 2 Pro · Enduro 3 / 4 · fenix 8 (all variants incl. Pro, Solar,
tactix 8, quatix 8) · fenix 9 (all variants) · fenix E · Forerunner 70 / 170 / 170 Music /
570 (42 & 47 mm) / 970 · MARQ Gen 3 · Venu 4 (41/45) / D2 Air X15 · Venu X1 · vivoactive 6.

**Forerunner 265: not listed → cannot capture audio.** Used for transport and Track B only.

Listing ≠ guaranteed capture. Always check `Audio.Capture.isFormatSupported` at runtime.

## Device facts to fill from the SDK (`Devices/<id>/compiler.json`) — TODO after SDK install
| Device | Product ID | CIQ API level | App memory | Display | Touch | Wi-Fi | Mic |
|---|---|---|---|---|---|---|---|
| Forerunner 265 | fr265? | ? | ? | ? | yes? | ? | not on Audio list |
| Forerunner 570 | ? | ≥6.0.3? | ? | ? | ? | ? | on Audio list |
| Forerunner 970 | fr970? | ≥6.0.3? | ? | ? | ? | ? | on Audio list |

## Format matrix (filled from capture-probe "Format matrix" on hardware)
Encoding of report entries: `container-codec-freq-channel` using API enum values
(container WAV=0 OGG=1; codec LPCM=0 OPUS=1; freq 8k=0 11.025k=1 12k=2 16k=3 22.05k=4 24k=5 32k=6 44.1k=7; mono=0 stereo=1).

| Device | Firmware | Supported formats | Filters |
|---|---|---|---|
| — | — | not yet measured | — |

## Known undocumented items (to measure)
Default capture settings · max `windowSize` · `onData` cadence · Opus bitrate ·
valid container/codec pairs · `stop()`→`onComplete` ordering · max duration ·
simulator microphone behaviour · Connect IQ "Audio" core-topic guide (not yet read —
page renders client-side; browser access to developer.garmin.com needs approval).
