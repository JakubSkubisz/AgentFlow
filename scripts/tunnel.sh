#!/usr/bin/env bash
# Expose the local backend over public HTTPS with a valid certificate.
#   Quick tunnel (random *.trycloudflare.com URL, changes every run):  scripts/tunnel.sh
#   Named tunnel (stable hostname, needs a Cloudflare account+domain): scripts/tunnel.sh <tunnel-name>
# Put the printed https:// URL into the watch app settings (Garmin Connect app → Connect IQ → AgentFlow).
set -euo pipefail
command -v cloudflared >/dev/null || { echo "install with: brew install cloudflared" >&2; exit 1; }
if [[ $# -eq 0 ]]; then
  exec cloudflared tunnel --url http://127.0.0.1:8000
else
  exec cloudflared tunnel run "$1"
fi
