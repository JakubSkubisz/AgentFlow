#!/usr/bin/env bash
# Builds the AgentFlow demo video (build/agentflow-demo.mp4) from the real apps:
#   1. watch: tour build (Tour.mc) in the Connect IQ simulator, captured with timestamps
#   2. phone: debug build in the iOS simulator, DemoMode.swift scenes, screenshots
#   3. compose.swift: composites devices, captions, beams and soundtrack; ffmpeg encodes
# Needs: Connect IQ SDK + JDK 21, Xcode with an iPhone simulator, ffmpeg.
# Usage: scripts/demo-video/make-demo.sh <work dir> [simulator UDID]
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
work="${1:?work dir}"; sim="${2:-$(xcrun simctl list devices available | grep -m1 -oE 'iPhone[^(]*\(([0-9A-F-]{36})\)' | grep -oE '[0-9A-F-]{36}')}"
here="$root/scripts/demo-video"
sdk="$(cat "$HOME/Library/Application Support/Garmin/ConnectIQ/current-sdk.cfg")"
export PATH="/opt/homebrew/opt/openjdk@21/bin:$PATH"
mkdir -p "$work/phone"

# 1. watch
AGENTFLOW_TOUR=1 "$root/scripts/build-watch.sh" agentflow fr265
open -a "$sdk/bin/ConnectIQ.app"; sleep 5
python3 "$here/capture.py" "$work" "$root/build/agentflow-fr265.prg" "$sdk"
cp "$HOME/Library/Application Support/Garmin/ConnectIQ/Devices/fr265/fr265.png" "$work/bezel.png"

# 2. phone
xcrun simctl boot "$sim" 2>/dev/null || true
xcodebuild -project "$root/ios/CompanionProbe/CompanionProbe.xcodeproj" -scheme CompanionProbe \
  -destination "id=$sim" -configuration Debug -derivedDataPath "$work/dd" build -quiet
xcrun simctl install "$sim" "$work/dd/Build/Products/Debug-iphonesimulator/CompanionProbe.app"
xcrun simctl privacy "$sim" grant microphone dev.agentflow.companionprobe
xcrun simctl ui "$sim" appearance dark
xcrun simctl status_bar "$sim" override --time "$(date +%-I:%M)" --batteryState charged --batteryLevel 100 \
  --cellularMode active --cellularBars 4 --wifiMode active --wifiBars 3 --operatorName ""
shot() {  # scene, file, extra launch args...
  xcrun simctl terminate "$sim" dev.agentflow.companionprobe 2>/dev/null || true
  xcrun simctl launch "$sim" dev.agentflow.companionprobe -AgentFlowDemo "$1" "${@:3}" >/dev/null
  sleep 4; xcrun simctl io "$sim" screenshot "$work/phone/$2.png" >/dev/null
}
shot base base; shot saved saved; shot ask ask
xcrun simctl status_bar "$sim" override --wifiMode failed --cellularMode searching
shot waiting waiting
xcrun simctl status_bar "$sim" override --wifiMode active --cellularMode active
shot online online; shot online search -AgentFlowDemoSearch run
xcrun simctl status_bar "$sim" clear

# 3. compose + encode
swiftc -O -o "$work/compose" "$here/compose.swift"
mkdir -p "$root/build"
"$work/compose" "$work" "$work/bezel.png" "$work/audio.wav" \
  | ffmpeg -v error -y -f rawvideo -pix_fmt bgra -s 1920x1080 -r 30 -i - -i "$work/audio.wav" \
      -c:v libx264 -preset slow -crf 17 -pix_fmt yuv420p -tune animation -c:a aac -b:a 192k -shortest \
      -movflags +faststart "$root/build/agentflow-demo.mp4"
echo "built $root/build/agentflow-demo.mp4"
