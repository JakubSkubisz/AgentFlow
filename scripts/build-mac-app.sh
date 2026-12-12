#!/usr/bin/env bash
# Builds the AgentFlow menu-bar app (ADR 0017) for a given AgentFlow server.
#   scripts/build-mac-app.sh https://your-server   ->  build/AgentFlow.app (+ build/AgentFlow-mac.zip)
# Bundles the helper (bridge) source, its lock file and uv (Apple silicon). Python 3.12 and
# httpx are downloaded by uv on the user's Mac on first launch. No keys or tokens are bundled.
set -euo pipefail
SERVER="${1:?usage: build-mac-app.sh https://server}"
[[ "$SERVER" == https://* ]] || { echo "server must be https://" >&2; exit 1; }
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/build/AgentFlow.app"
UV="$(readlink -f "$(command -v uv)")"
file "$UV" | grep -q arm64 || { echo "need an arm64 uv binary" >&2; exit 1; }

swift build --package-path "$ROOT/mac-app" -c release --arch arm64 2>&1 | grep -E "error|warning" && exit 1
BIN="$(swift build --package-path "$ROOT/mac-app" -c release --arch arm64 --show-bin-path)/AgentFlow"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/bridge"
cp "$BIN" "$APP/Contents/MacOS/AgentFlow"
rsync -a --exclude __pycache__ "$ROOT/bridge/agentflow_bridge" "$APP/Contents/Resources/bridge/"
cp "$ROOT/bridge/pyproject.toml" "$ROOT/bridge/uv.lock" "$APP/Contents/Resources/bridge/"
# Changes whenever the helper changes, so the app reinstalls it on the next launch.
(cd "$APP/Contents/Resources/bridge" && find . -type f | sort | xargs shasum | shasum | cut -c1-16) \
  > "$APP/Contents/Resources/bridge/VERSION"
cp "$UV" "$APP/Contents/Resources/uv"
printf '%s\n' "${SERVER%/}" > "$APP/Contents/Resources/server.txt"
cat > "$APP/Contents/Info.plist" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>AgentFlow</string>
  <key>CFBundleDisplayName</key><string>AgentFlow</string>
  <key>CFBundleIdentifier</key><string>com.agentflow.mac</string>
  <key>CFBundleExecutable</key><string>AgentFlow</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.2</string>
  <key>CFBundleVersion</key><string>2</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSAppleEventsUsageDescription</key><string>AgentFlow types the words you dictate on your watch at the cursor (Type on Mac).</string>
</dict></plist>
PL
codesign --force --deep -s - "$APP" 2>/dev/null   # ad hoc; other Macs need a Developer ID + notarization
(cd "$ROOT/build" && rm -f AgentFlow-mac.zip && ditto -c -k --keepParent AgentFlow.app AgentFlow-mac.zip)
if grep -rIl -E "sk-[A-Za-z0-9]{8}|re_[A-Za-z0-9]{8}|BEGIN .*PRIVATE" "$APP"; then
  echo "secret-looking text in the bundle" >&2; exit 1
fi
echo "built $APP (server: $SERVER)"
