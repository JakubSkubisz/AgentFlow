#!/usr/bin/env bash
# Builds "AgentFlow Helper Installer.app" (ADR 0016) for a given AgentFlow server.
#   scripts/build-mac-helper.sh https://your-server   ->  build/AgentFlow Helper Installer.app (+ .zip)
# Bundles the bridge source, its lock file and the uv binary (Apple silicon). Python 3.12 and
# httpx are downloaded by uv on the user's Mac during install. No keys or tokens are bundled.
set -euo pipefail
SERVER="${1:?usage: build-mac-helper.sh https://server}"
[[ "$SERVER" == https://* ]] || { echo "server must be https://" >&2; exit 1; }
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/build/AgentFlow Helper Installer.app"
UV="$(readlink -f "$(command -v uv)")"
file "$UV" | grep -q arm64 || { echo "need an arm64 uv binary" >&2; exit 1; }
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/bridge"
cp "$ROOT/mac-helper/installer.sh" "$APP/Contents/MacOS/installer"
chmod 755 "$APP/Contents/MacOS/installer"
rsync -a --exclude __pycache__ "$ROOT/bridge/agentflow_bridge" "$APP/Contents/Resources/bridge/"
cp "$ROOT/bridge/pyproject.toml" "$ROOT/bridge/uv.lock" "$APP/Contents/Resources/bridge/"
cp "$UV" "$APP/Contents/Resources/uv"
printf '%s\n' "${SERVER%/}" > "$APP/Contents/Resources/server.txt"
cat > "$APP/Contents/Info.plist" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>AgentFlow Helper Installer</string>
  <key>CFBundleIdentifier</key><string>com.agentflow.helper-installer</string>
  <key>CFBundleExecutable</key><string>installer</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
</dict></plist>
PL
codesign --force --deep -s - "$APP" 2>/dev/null   # ad hoc; other Macs need a Developer ID + notarization
(cd "$ROOT/build" && rm -f AgentFlow-Helper-Installer.zip && ditto -c -k --keepParent "AgentFlow Helper Installer.app" AgentFlow-Helper-Installer.zip)
grep -rIl -E "sk-|re_[A-Za-z0-9]{8}|BEGIN .*PRIVATE" "$APP" && { echo "secret-looking text in the bundle" >&2; exit 1; }
echo "built $APP (server: $SERVER)"
