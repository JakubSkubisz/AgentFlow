#!/usr/bin/env bash
# Layout check: screenshots every AgentFlow watch screen (Gallery.mc) in the Connect IQ
# simulator. Simulator only: it shows what fits, not how the real watch behaves.
# Usage: scripts/watch-gallery.sh <out dir> [device ...]   (default: fr265 fr265s)
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
out="${1:?out dir}"; shift
devices=("${@:-fr265 fr265s}"); [ $# -eq 0 ] && devices=(fr265 fr265s)
sdk="$(cat "$HOME/Library/Application Support/Garmin/ConnectIQ/current-sdk.cfg")"
export PATH="/opt/homebrew/opt/openjdk@21/bin:$PATH"
open -a "$sdk/bin/ConnectIQ.app"; sleep 6   # also brings a hidden simulator window forward
for d in "${devices[@]}"; do
  AGENTFLOW_GALLERY=1 "$root/scripts/build-watch.sh" agentflow "$d" >/dev/null
  mkdir -p "$out/$d"; rm -f "$out/$d"/*.png
  python3 - "$sdk" "$root/build/agentflow-$d.prg" "$d" "$out/$d" "$root/scripts/demo-video/winid.swift" <<'PY'
import subprocess, sys, time, os
sdk, prg, dev, out, winid = sys.argv[1:]
p = subprocess.Popen([os.path.join(sdk, "bin", "monkeydo"), prg, dev], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, bufsize=1)
wid = None
for line in p.stdout:
    if line.startswith("GALLERY END"): break
    if not line.startswith("GALLERY "): continue
    _, n, name = line.split()
    time.sleep(0.8)
    if wid is None:
        ids = subprocess.run(["swift", winid], capture_output=True, text=True).stdout.split()
        wid = ids[0] if ids else None
    subprocess.run(["screencapture", "-x", "-o", f"-l{wid}", os.path.join(out, f"{int(n):02d}-{name}.png")])
    print(dev, n, name, flush=True)
p.terminate()
PY
done
