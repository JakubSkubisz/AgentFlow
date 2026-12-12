#!/usr/bin/env bash
# Desktop bridge for Claude Code tasks (ADR 0009). Runs on the user's Mac and drives the
# user's own Claude Code install (`claude`), signed in by the user through Anthropic's
# own flow (Pro/Max plan or their own API key). Config: ~/.agentflow/bridge.toml.
set -euo pipefail
cd "$(dirname "$0")/../bridge"
if [[ ! -f ~/.agentflow/bridge.toml || ! -f ~/.agentflow/bridge-token ]]; then
  echo "missing ~/.agentflow/bridge.toml or bridge-token (scripts/agentflow-admin.sh bridge-token ~/.agentflow/bridge-token)" >&2
  exit 1
fi
exec uv run python -m agentflow_bridge
