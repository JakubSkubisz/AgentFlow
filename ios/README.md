# iOS companion probe (Track B) — not yet built

Purpose: FR265 (no Audio.Capture) acts as push-to-talk remote. Watch sends
`{"cmd":"start"|"stop"}` via `Communications.transmit()`; this app records with the
iPhone mic (AVAudioRecorder, m4a/AAC 16 kHz mono), uploads via the same
`/v0/recordings` protocol (`source:"phone"`, `container:"m4a"`, `codec:"aac"`),
and sends `{"type":"transcript","text":…}` back to the watch.

Before writing code: read Garmin's official Connect IQ Mobile SDK for iOS
documentation and sample app (device selection via Garmin Connect, app-message
registration, message size limits, background behaviour). No API will be used that
is not in that SDK's documentation.

Prereqs: Xcode (installed), Apple ID personal team or paid program, iPhone in developer mode.
