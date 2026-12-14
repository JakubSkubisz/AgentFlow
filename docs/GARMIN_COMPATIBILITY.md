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

Forerunners (device files downloaded later):

| Product ID | Device | CIQ | watch-app memory | Display | Audio.Capture |
|---|---|---|---|---|---|
| fr265 | Forerunner 265 | **5.2.0** | 768 KB | 416×416 AMOLED | no |
| fr265s | Forerunner 265s | **5.2.0** | 768 KB | 360×360 AMOLED | no |
| fr57042mm | Forerunner 570 42mm | 6.0.3 | 768 KB | 390×390 AMOLED | listed |
| fr57047mm | Forerunner 570 47mm | 6.0.3 | 768 KB | 454×454 AMOLED | listed |
| fr970 | Forerunner 970 | 6.0.3 | 768 KB | 454×454 AMOLED | listed |

**FR265 is CIQ 5.2.0, below 6.0.3.** A raw ByteArray `:body` may be unavailable on it, so the
FR265 benchmark runs both raw and base64 modes, and the results decide which mode is used.

Build status (compiler only, not run): capture-probe builds for fr57042mm, fr57047mm, fr970,
vivoactive6, venux1 and fenix847mm. remote-probe builds for fr265 and fr265s.

## Format matrix (filled from capture-probe "Format matrix" on hardware)
Encoding of report entries: `container-codec-freq-channel` using API enum values
(container WAV=0 OGG=1; codec LPCM=0 OPUS=1; freq 8k=0 11.025k=1 12k=2 16k=3 22.05k=4 24k=5 32k=6 44.1k=7; mono=0 stereo=1).

| Device | Firmware | Supported formats | Filters |
|---|---|---|---|
| — | — | not yet measured | — |

## Other APIs the AgentFlow watch app relies on (SDK 9.3.1 local docs, read 2026-12-13)
- `Communications.registerForPhoneAppMessages(method)` (API 1.0.0): "If there are messages waiting
  for the app when this function is called, the callback will immediately be called once for each
  waiting message." So a closed app gets its old messages when it opens. ADR 0027 ignores messages
  until Home has shown, and the phone holds task messages while the watch is away.
- `Communications.transmit(data, options, listener)`: all watch → phone commands, including
  `ping`, `away` and `seen` (ADR 0027).
- `Graphics.fitTextToArea(text, font, width, height, truncate)`: "The text to fit into the given
  area, which may include newlines". Reminders and Claude Code folders put the time or folder on
  their own line (ADR 0026/0027).
- Connect IQ Mobile SDK for iOS (`ConnectIQ.h`): `openAppRequest:completion:` "Sends an open app
  request message request to the device". Used by the phone when the watch has left AgentFlow
  (ADR 0027). FR265 (hardware, 2026-12-13): `Failure_PromptNotDisplayed` both times, about 3 s
  after the app closed ("received by the device but it chose not to display a message prompt",
  `IQConstants.h`). Garmin doesn't document when the watch shows the prompt.
- Not used: `Background.registerForPhoneAppMessageEvent` / `requestApplicationWake` (background
  services). The FR265 is listed for them, but walk-away works without a background permission.

## Known undocumented items (to measure)
- **START button events on the FR265** (*verified on hardware*, 2026-12-12, ADR 0015). `onKeyPressed` and
  `onSelect` both fire when START goes down. `onKeyReleased` did not reach the app after the press switched
  to a new view. So a held START can't be detected by its release this way.
Default capture settings · max `windowSize` · `onData` cadence · Opus bitrate ·
valid container/codec pairs · `stop()`→`onComplete` ordering · max duration ·
simulator microphone behaviour · Connect IQ "Audio" core-topic guide (not yet read —
page renders client-side; browser access to developer.garmin.com needs approval).
