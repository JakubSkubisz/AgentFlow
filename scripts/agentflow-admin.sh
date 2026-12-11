#!/usr/bin/env bash
# Server-side admin CLI (pair-confirm, devices, revoke, purge-stale, recordings).
set -euo pipefail
cd "$(dirname "$0")/../backend"
exec uv run --env-file .env python -m app.cli "$@"
