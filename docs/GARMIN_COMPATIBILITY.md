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

## Device facts from the SDK (`Devices/<id>/compiler.json`, SDK 9.3.1)
Every installed device whose highest part-number CIQ version is ≥ 6.0.3:

| Product ID | Device | CIQ | watch-app memory | Display |
|---|---|---|---|---|
| fenix843mm | fēnix 8 43mm | 6.0.3 | 768 KB | 416×416 AMOLED |
| fenix847mm | fēnix 8 47/51mm, tactix 8, quatix 8 | 6.0.3 | 768 KB | 454×454 AMOLED |
| fenix8pro47mm | fēnix 8 Pro 47/51mm / MicroLED | 6.0.3 | 768 KB | 454×454 AMOLED |
| fenix8solar47mm / 51mm | fēnix 8 Solar | 6.0.3 | 768 KB | 260×260 / 280×280 MIP |
| fenix943mm / 947mm | fēnix 9 | 6.0.3 | 768 KB | 416×416 / 454×454 AMOLED |
| fenix9pro43mm / 47mm / 51mm | fēnix 9 Pro | 6.0.3 | 768 KB | 416 / 454 / 466 AMOLED |
| fenix9prosolar47mm / 51mm | fēnix 9 Pro Solar | 6.0.3 | 768 KB | 260 / 280 MIP |
| marq3 | MARQ Gen 3 | 6.0.3 | 768 KB | 454×454 AMOLED |
| venu441mm / venu445mm | Venu 4 41 / 45mm, D2 Air X15 | 6.0.3 | 768 KB | 390 / 454 AMOLED |
| venux1 | Venu X1 | 6.0.3 | 768 KB | 448×486 AMOLED (rectangular) |
| vivoactive6 | vívoactive 6 | 6.0.3 | 768 KB | 390×390 AMOLED |

Reference point below 6.0.3: `vivoactive5` = CIQ 5.2.0.

**Forerunner device files (fr265, fr570, fr970) are not downloaded yet.** Download them in the
SDK Manager, then add their rows here. In particular, the FR265's CIQ level decides whether
raw `:body` uploads can work on it.

Build status (compiler only, not run): capture-probe builds for vivoactive6, venux1 and
fenix847mm. remote-probe builds when test-compiled against vivoactive5 and vivoactive6.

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
