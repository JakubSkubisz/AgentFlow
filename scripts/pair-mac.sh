#!/usr/bin/env bash
# Pair this Mac with your AgentFlow account (Phase 5, ADR 0012): shows a 6-digit code to
# enter on the iPhone (Setup → Devices → Add a watch or Mac). Needs ~/.agentflow/bridge.toml.
set -euo pipefail
cd "$(dirname "$0")/../bridge"
exec uv run python -m agentflow_bridge pair
