#!/usr/bin/env bash
# Expose the local backend (127.0.0.1:8000) over public HTTPS with a valid certificate.
#
#   scripts/tunnel.sh funnel        Tailscale Funnel: stable https://<mac>.<tailnet>.ts.net URL (ADR 0005).
#                                   Runs in the background and survives reboots; prints the URL and exits.
#   scripts/tunnel.sh funnel-off    Stop the Funnel.
#   scripts/tunnel.sh               Cloudflare quick tunnel (random *.trycloudflare.com URL, changes every run).
#   scripts/tunnel.sh <name>        Cloudflare named tunnel (stable hostname, needs a Cloudflare account + domain).
#
# A new URL means rebuilding both apps (scripts/build-watch.sh, xcodebuild AGENTFLOW_SERVER_URL=...).
set -euo pipefail

tailscale_cli() {
  if command -v tailscale >/dev/null; then echo tailscale; return; fi
  local app=/Applications/Tailscale.app/Contents/MacOS/Tailscale
  [[ -x $app ]] && { echo "$app"; return; }
  echo "Tailscale not found: brew install --cask tailscale-app, then log in from the menu bar" >&2
  exit 1
}

case "${1:-}" in
  funnel)
    ts=$(tailscale_cli)
    "$ts" funnel --bg 8000
    host=$("$ts" status --json | python3 -I -c 'import json,sys; print(json.load(sys.stdin)["Self"]["DNSName"].rstrip("."))')
    echo "Stable URL: https://$host"
    ;;
  funnel-off)
    ts=$(tailscale_cli)
    "$ts" funnel --https=443 off
    ;;
  "")
    command -v cloudflared >/dev/null || { echo "install with: brew install cloudflared" >&2; exit 1; }
    exec cloudflared tunnel --url http://127.0.0.1:8000
    ;;
  *)
    command -v cloudflared >/dev/null || { echo "install with: brew install cloudflared" >&2; exit 1; }
    exec cloudflared tunnel run "$1"
    ;;
esac
