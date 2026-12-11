# iOS companion probe (Track B)

The Forerunner 265 has no Audio.Capture, so it acts as a push-to-talk remote.
The watch (`garmin/remote-probe`) sends `{"cmd":"start"|"stop"}` with
`Communications.transmit()`. This app records with the iPhone mic (AAC in .m4a,
16 kHz mono, 24 kbps), uploads through `/v0/recordings`
(`source:"phone"`, `container:"m4a"`, `codec:"aac"`), and sends
`{"type":"transcript","text":…}` back to the watch.

Status: **builds and launches in the iOS Simulator (2026-12-10). Not yet run on an iPhone.**
The Simulator can't reach the watch, because Garmin Connect isn't available there.

## SDK
Garmin Connect IQ Mobile SDK for iOS **1.8.0**, pulled in via Swift Package Manager
(`https://github.com/garmin/connectiq-companion-app-sdk-ios`, exact version).
Calls used are only those declared in the framework headers (`ConnectIQ.h`, `IQApp.h`,
`IQDevice.h`, `IQConstants.h`). Info.plist keys follow Garmin's example app:
- the `agentflow-ciq` URL scheme
- `gcm-ciq` under `LSApplicationQueriesSchemes`
- Bluetooth and microphone usage strings
- `bluetooth-central` background mode

## Run on your iPhone
1. Open `ios/CompanionProbe/CompanionProbe.xcodeproj` in Xcode.
2. Target → Signing & Capabilities: pick your Apple ID team. If the bundle ID
   `dev.agentflow.companionprobe` is taken, change it.
3. Connect the iPhone (Developer Mode on) and press Run.
4. In the app:
   - Enter the tunnel URL and tap **Pair with server**.
   - Confirm the code with `scripts/agentflow-admin.sh pair-confirm <code>`.
   - Tap **Select watch in Garmin Connect**.
5. Keep the app in the foreground. iOS does not let it start recording from the background.

The app's Swift code uses the remote-probe app id `f3b55b71-a001-4ef9-be45-8319e234db68`.
If `garmin/remote-probe/manifest.xml` changes its id, update `WatchLink.swift` to match.
