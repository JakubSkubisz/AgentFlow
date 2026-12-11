# ADR 0003 — Microphone source chosen by device capability

- Status: accepted (the user chose the direction on 2026-12-11), amended by ADR 0004 (one iPhone app for all watches). Each part below is still *unverified* until it is tested on hardware.
- Context:
  - Many target watches have no microphone. The Forerunner 265 is not on the `Toybox.Audio` device list (docs/GARMIN_COMPATIBILITY.md).
  - Track B works on hardware, but the iPhone app must be open in the foreground. iOS blocks *starting* the mic from the background (`cannotStartRecording`).
  - Track B also clips the first word (TECHNICAL_VALIDATION B2 #6).
  - Watches with `Audio.Capture` (FR570/970, fēnix 8/9, Venu 4/X1, vívoactive 6 and others) can record on the watch, foreground only.

## Decision
The app picks its microphone at runtime. Both sources implement the existing interface in `Session.mc` (`start`/`stop`/`cancel`/`readyError`/`name`).

| Device | Mic source | How audio leaves the watch |
|---|---|---|
| Has `Audio.Capture`: `(Toybox has :Audio) && (Audio has :Capture)` and `Audio.Capture.isFormatSupported(fmt)` | **WatchMic** (Track A) | Chunks sent to the **AgentFlow iPhone app** with `Communications.transmit` (amended by ADR 0004). Fallback: `makeWebRequest` through Garmin Connect straight to the backend |
| No `Audio.Capture` (e.g. FR265) | **PhoneMic** (Track B) | Watch START → companion app records → HTTPS |

- **Settings → Microphone:** Auto (default), Watch, or iPhone. The override is for testing and for watches whose mic performs badly.
- **Home** keeps showing the active source ("Watch mic ready" / "iPhone mic ready"), as `micName()` already does.

### PhoneMic: removing the "app must be open" requirement
In order of preference:

1. **Armed mode (build first).**
   - The user arms the mic once in the iPhone app, in the foreground. iOS then lets the recording session keep running in the background (`audio` background mode), even with the phone locked.
   - Audio is discarded until the watch sends `start`. Only the stretch between `start` and `stop` is uploaded, plus about 0.5 s of pre-roll, which should fix the clipped first word.
   - A Live Activity shows that the mic is armed. The orange mic dot stays on, battery use goes up, and a call or Siri ends the session. The session can't restart from the background, so the watch must show a clear error, for example "Phone mic not armed. Open the iPhone app."
   - This also keeps the companion app awake, so the watch's messages arrive reliably.
2. **Push to Talk framework (experiment).**
   - Apple documents that `PTChannelManager.requestBeginTransmitting` may start from the background "following a characteristic change" from a CoreBluetooth device.
   - The Connect IQ iOS SDK app connects to the watch itself rather than through Garmin Connect, so the watch's `start` message *may* qualify.
   - Unverified. Needs the Push to Talk capability, probably the paid Apple Developer Program, and a hardware test that includes a suspended app.
3. **Desk mode (later, with the Mac dictation helper).**
   - At the desk, START calls the Mac backend directly with `makeWebRequest` through Garmin Connect. The Mac records with its own mic, which has no background restriction.
   - No iPhone app is needed.

**Ruled out:** `AudioRecordingIntent`, i.e. Shortcuts or the Action Button. Apple engineers say it cannot start a recording from the background or from a Bluetooth button press.

### WatchMic notes
- Capture is foreground-only (`CAPTURE_ERR_BACKGROUNDED`).
- Upload chunks as they arrive, one request in flight, with bounded retries and queue (CLAUDE.md).
- `Communications.transmit` has no documented size limit, only watch memory, according to a Garmin forum answer that is not official. Measure chunk size, throughput and reliability on hardware.
- Fallback path: FR265 needed base64-in-JSON at ≤16 KB per `makeWebRequest`. Measure again on CIQ 6.0.3 devices, where raw `ByteArray` bodies may work.
- Later: keep a bounded buffer on the watch and sync when the phone link returns (Pebble Index 01 pattern).

## Consequences
- One app serves both kinds of device, and the screens do not change.
- PhoneMic gains a new iPhone app state (Armed / Not armed) and new watch errors.
- Armed mode keeps the mic technically open. The app must discard audio outside `start`/`stop` and say so plainly in the iPhone app.

## Sources
- [Push to Talk: Creating a Push to Talk app](https://developer.apple.com/documentation/pushtotalk/creating-a-push-to-talk-app)
- [Apple DTS on Bluetooth-triggered Push to Talk](https://developer.apple.com/forums/thread/804205)
- [Apple DTS: `AudioRecordingIntent` can't start from a Bluetooth button](https://developer.apple.com/forums/thread/815725)
- [Garmin Connect IQ Mobile SDK for iOS](https://developer.garmin.com/connect-iq/core-topics/mobile-sdk-for-ios)
