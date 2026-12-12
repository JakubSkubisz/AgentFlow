# AgentFlow Helper installer (ADR 0016)

`installer.sh` is the whole installer. It runs inside `AgentFlow Helper Installer.app`.

Build the app for a server:

    scripts/build-mac-helper.sh https://your-server

This writes `build/AgentFlow Helper Installer.app` and a `.zip` of it.

On the Mac it installs:

- `~/Library/Application Support/AgentFlow/Helper`: the bridge, `uv` and a private Python
- `~/Library/LaunchAgents/com.agentflow.helper.plist`: starts the helper at login
- `~/.agentflow/bridge.toml` and `bridge-token`: settings and pairing (token mode 0600)
- `~/Library/Logs/AgentFlow/`: `helper.log` and `install.log`

Open the app again to update or uninstall.
