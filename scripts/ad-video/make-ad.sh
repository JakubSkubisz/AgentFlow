#!/usr/bin/env bash
# Builds the "A day with AgentFlow" ad (build/agentflow-ad.mp4) from the real apps:
#   1. watch: ad build (AdTour.mc) in the Connect IQ simulator, captured with timestamps
#   2. phone: debug build in the iOS simulator, DemoMode ad0…ad5 scenes, screenshots
#   3. compose.swift: devices, captions, Mac and AI-app illustrations, soundtrack; ffmpeg encodes
# Needs: Connect IQ SDK + JDK 21, Xcode with an iPhone simulator, ffmpeg.
# Usage: scripts/ad-video/make-ad.sh <work dir> [simulator UDID] [--stills t1,t2,...]
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
work="${1:?work dir}"; sim="${2:-$(xcrun simctl list devices available | grep -m1 -oE 'iPhone[^(]*\(([0-9A-F-]{36})\)' | grep -oE '[0-9A-F-]{36}')}"
here="$root/scripts/ad-video"
sdk="$(cat "$HOME/Library/Application Support/Garmin/ConnectIQ/current-sdk.cfg")"
export PATH="/opt/homebrew/opt/openjdk@21/bin:$PATH"
mkdir -p "$work/phone"

if [ -z "${SKIP_CAPTURE:-}" ]; then
  # 1. watch
  AGENTFLOW_AD=1 "$root/scripts/build-watch.sh" agentflow fr265 >/dev/null
  open -a "$sdk/bin/ConnectIQ.app"; sleep 6
  python3 "$here/capture.py" "$work" "$root/build/agentflow-fr265.prg" "$sdk" "$root/scripts/demo-video/winid.swift"
  cp "$HOME/Library/Application Support/Garmin/ConnectIQ/Devices/fr265/fr265.png" "$work/bezel.png"

  # 2. phone
  xcrun simctl boot "$sim" 2>/dev/null || true
  xcodebuild -project "$root/ios/CompanionProbe/CompanionProbe.xcodeproj" -scheme CompanionProbe \
    -destination "id=$sim" -configuration Debug -derivedDataPath "$work/dd" build -quiet
  xcrun simctl install "$sim" "$work/dd/Build/Products/Debug-iphonesimulator/CompanionProbe.app"
  xcrun simctl ui "$sim" appearance dark
  shot() {  # scene, file, clock, extra launch args...
    xcrun simctl terminate "$sim" dev.agentflow.companionprobe 2>/dev/null || true
    xcrun simctl status_bar "$sim" override --time "$3" --batteryState charged --batteryLevel 100 \
      --cellularMode active --cellularBars 4 --wifiMode active --wifiBars 3 --operatorName ""
    xcrun simctl launch "$sim" dev.agentflow.companionprobe -AgentFlowDemo "$1" "${@:4}" >/dev/null
    sleep 4; xcrun simctl io "$sim" screenshot "$work/phone/$2.png" >/dev/null 2>&1
  }
  shot ad0 list0 "6:41"
  shot ad1 list1 "6:43";  shot ad1 detail1 "6:43" -AgentFlowDemoOpen newest
  shot ad2 list2 "8:11";  shot ad2 detail2 "8:11" -AgentFlowDemoOpen newest
  shot ad3 list3 "10:34"; shot ad3 detail3 "10:34" -AgentFlowDemoOpen newest
  shot ad4 list4 "1:16"
  shot ad5 list5 "6:33"
  xcrun simctl status_bar "$sim" clear
fi

# 3. compose + encode
swiftc -O -o "$work/compose" "$here/compose.swift"
if [ "${3:-}" = "--stills" ]; then
  mkdir -p "$work/stills"; "$work/compose" "$work" "$work/bezel.png" "$work/audio.wav" "$work/stills" "$4"; exit 0
fi
mkdir -p "$root/build"
"$work/compose" "$work" "$work/bezel.png" "$work/audio.wav" \
  | ffmpeg -v error -y -f rawvideo -pix_fmt bgra -s 1920x1080 -r 30 -i - -i "$work/audio.wav" \
      -c:v libx264 -preset slow -crf 17 -pix_fmt yuv420p -tune animation -c:a aac -b:a 192k -shortest \
      -movflags +faststart "$root/build/agentflow-ad.mp4"
echo "built $root/build/agentflow-ad.mp4"
