#!/usr/bin/env bash
# Desktop bridge for Claude Code tasks (ADR 0009). Runs on the user's Mac with the
# user's own Claude credentials: ANTHROPIC_API_KEY if exported, else the Console
# sign-in from `ant auth login`. Config: ~/.agentflow/bridge.toml.
set -euo pipefail
cd "$(dirname "$0")/../bridge"
if [[ ! -f ~/.agentflow/bridge.toml || ! -f ~/.agentflow/bridge-token ]]; then
  echo "missing ~/.agentflow/bridge.toml or bridge-token (scripts/agentflow-admin.sh bridge-token ~/.agentflow/bridge-token)" >&2
  exit 1
fi
exec uv run python -m agentflow_bridge
