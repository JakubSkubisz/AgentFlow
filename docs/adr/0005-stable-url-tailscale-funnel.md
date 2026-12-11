# ADR 0005 — Stable public URL with Tailscale Funnel

- Status: accepted (the user chose Tailscale on 2026-12-11; ROADMAP idea #8)
- Context:
  - The backend is reached through a Cloudflare *quick* tunnel. Its `*.trycloudflare.com` URL changes on every run.
  - The URL is baked into both apps, so every test session meant rebuilding the watch app and the iPhone app, sideloading the watch app again and re-pairing the watch (HANDOFF §3).
  - A Cloudflare *named* tunnel needs a domain on Cloudflare, which the user doesn't have.

## Decision
Expose the backend with **Tailscale Funnel**: `scripts/tunnel.sh funnel` runs `tailscale funnel --bg 8000`.

- **URL:** a fixed `https://<mac-name>.<tailnet>.ts.net`, with a certificate issued by Tailscale. It stays the same across sessions and reboots, and `--bg` keeps the Funnel running until it is turned off.
- **Path:** watch / iPhone → public internet → Tailscale Funnel relay → `tailscaled` on the Mac → `127.0.0.1:8000`.
  - The backend still binds to 127.0.0.1 only (CLAUDE.md).
  - Funnel listens only on 443, 8443 or 10000; we use 443.
- **The quick tunnel stays as a fallback** (`scripts/tunnel.sh` with no argument).

## Security
- The URL is public, just as the quick tunnel's was. Device pairing, hashed expiring tokens, rate limits, size limits and the audit log remain the only gate (docs/SECURITY.md).
- A stable URL is easier to find than a random one. That is acceptable because no endpoint works without a token, apart from `healthz` and starting a pairing; a pairing still has to be confirmed on the Mac.
- The backend requires `X-Forwarded-Proto: https` from the proxy. This must be checked on the Funnel path (see TECHNICAL_VALIDATION).
- The Mac joins the user's tailnet. Funnel needs the `funnel` node attribute in the tailnet policy. The user enables it in their own admin console; we never change their account settings.

## Consequences
- One last rebuild of both apps with the stable URL; after that, sessions need only `scripts/run-backend.sh` (the Funnel is already up).
- The Mac must be awake and running Tailscale for the watch to reach the server, as before.

## Sources
- [Tailscale Funnel](https://tailscale.com/docs/features/tailscale-funnel)
- [`tailscale funnel` command](https://tailscale.com/docs/reference/tailscale-cli/funnel)
