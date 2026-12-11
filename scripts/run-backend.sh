#!/usr/bin/env bash
# Run the backend on localhost only. Public access goes exclusively through the
# HTTPS tunnel (scripts/tunnel.sh), which terminates TLS and sets X-Forwarded-Proto.
set -euo pipefail
cd "$(dirname "$0")/../backend"
if [[ ! -f .env ]]; then
  echo "backend/.env missing — copy backend/.env.example to backend/.env and fill in OPENAI_API_KEY" >&2
  exit 1
fi
exec uv run --env-file .env uvicorn app.main:create_app --factory --host 127.0.0.1 --port 8000 --proxy-headers
