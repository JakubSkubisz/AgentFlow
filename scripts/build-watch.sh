#!/usr/bin/env bash
# Build a probe for one device, optionally with the server URL baked in as the
# default of the `serverUrl` setting. Sideloaded apps may not receive settings
# from the Garmin Connect phone app, so for Phase 0 sideload testing the URL is
# compiled in. The URL is not a secret; tokens are obtained by pairing at runtime.
# Tracked files are never modified: resources are copied to a temp dir.
#
#   scripts/build-watch.sh remote-probe fr265 https://xyz.trycloudflare.com
#   scripts/build-watch.sh capture-probe fr970            # no URL baked in
set -euo pipefail
probe="${1:?probe: remote-probe | capture-probe}"
device="${2:?device id, e.g. fr265}"
url="${3:-}"

root="$(cd "$(dirname "$0")/.." && pwd)"
sdk="$(cat "$HOME/Library/Application Support/Garmin/ConnectIQ/current-sdk.cfg")"
key="$HOME/.garmin/developer_key.der"
export PATH="/opt/homebrew/opt/openjdk@21/bin:$PATH"

if [[ -n "$url" && "$url" != https://* ]]; then
  echo "server URL must start with https://" >&2
  exit 1
fi

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
cp -R "$root/garmin/common/resources" "$tmp/common-resources"
if [[ -n "$url" ]]; then
  python3 - "$tmp/common-resources/settings/settings.xml" "$url" <<'EOF'
import sys, re
p, url = sys.argv[1], sys.argv[2]
s = open(p).read()
s, n = re.subn(r'(<property id="serverUrl" type="string">)[^<]*(</property>)', r'\g<1>' + url + r'\g<2>', s)
assert n == 1, "serverUrl property not found"
open(p, "w").write(s)
EOF
fi

tour=false; [ -n "${AGENTFLOW_TOUR:-}" ] && tour=true
gallery=false; [ -n "${AGENTFLOW_GALLERY:-}" ] && gallery=true
ad=false; [ -n "${AGENTFLOW_AD:-}" ] && ad=true
mkdir -p "$tmp/config"
cat > "$tmp/config/BuildConfig.mc" <<EOF
module BuildConfig {
    const DEFAULT_SERVER_URL = "$url";
    const TOUR = $tour;
    const GALLERY = $gallery;
    const AD = $ad;
}
EOF

cat > "$tmp/monkey.jungle" <<EOF
project.manifest = $root/garmin/$probe/manifest.xml
base.sourcePath = $root/garmin/$probe/source;$root/garmin/common/source;$tmp/config
base.resourcePath = $root/garmin/$probe/resources;$tmp/common-resources
EOF

mkdir -p "$root/build"
out="$root/build/$probe-$device.prg"
"$sdk/bin/monkeyc" -f "$tmp/monkey.jungle" -d "$device" -o "$out" -y "$key"
echo "built $out${url:+ (server: $url)}"
