# ADR 0016: Mac installer for the helper (desktop bridge)

- Status: **superseded by ADR 0017** (menu-bar app), the same day. It was installed once on the user's Mac (12:36): it finished, and the LaunchAgent ran the helper. The app then took over.
- Originally: accepted. The user asked "make a simple mac installer for the helper" on 2026-12-12.
- Context: the Claude plan path (ADR 0009, 0010) needs the bridge running on the user's Mac. Until now
  that meant Terminal scripts (`pair-mac.sh`, `run-bridge.sh`), which a non-developer can't do.

## Decision
- **A double-click app:** `AgentFlow Helper Installer.app`, built by `scripts/build-mac-helper.sh <server>`.
  - It is a shell script (`mac-helper/installer.sh`) inside an app bundle. Every step is a normal
    macOS window (`osascript` dialogs and the folder picker); there is no Terminal.
  - Bundled: the bridge source, its `uv.lock`, the `uv` binary (Apple silicon) and the server URL.
    No keys or tokens; the build stops if secret-looking text is found.
- **Steps:**
  1. **Claude Code:** finds the user's own `claude`. If it's missing, it opens Anthropic's install page
     (code.claude.com/docs/en/setup). If it isn't signed in (`claude auth status --json`), it opens
     Terminal running `claude`, so the user signs in through Anthropic's own flow. AgentFlow never sees
     the sign-in.
  2. **Install:** files go to `~/Library/Application Support/AgentFlow/Helper`. uv sets up its own
     Python 3.12 there (`--managed-python`, downloaded on first install), so nothing depends on
     Homebrew or the system Python.
  3. **Folders:** the macOS folder picker, multiple selection. The home folder and the whole disk are
     refused. Each folder is named after itself, and a folder that already had a name keeps it,
     because Always-allowed rules are stored per name. Other settings (budget, model, turns) are
     kept, and the old config is backed up to `bridge.toml.bak`.
  4. **Pairing:** skipped if the Mac's token still works (`setup check`). Otherwise the code is shown in
     a window that closes by itself once the phone has accepted it (Setup → Devices).
  5. **Start at login:** a LaunchAgent `com.agentflow.helper` runs the bridge (restart on failure,
     30 s throttle). Logs go to `~/Library/Logs/AgentFlow/`.
- **Running it again** offers Update (keep or change folders) or Uninstall. Uninstall removes the
  LaunchAgent and files and can also forget the pairing. It reminds the user to remove the Mac in
  Setup → Devices.
- **Refuses** to install while a helper started from Terminal is running, so there are never two.

## Limits
- Ad-hoc signed: it opens on the Mac that built it. Giving it to other people needs an Apple Developer
  ID ($99/year) and notarization, or macOS will block it.
- Apple silicon only: the bundled uv is arm64.
- "Type on Mac" under a LaunchAgent may need Accessibility permission for the helper's Python. To be
  checked on hardware (MH-1).

## Verification
- Bridge tests 27/27 (*mock*), including the config writer (keeps settings and names, refuses the
  home folder and http) and the pairing code hand-off.
- Headless run of the install steps in a scratch home folder:
  - its own Python 3.12 was downloaded;
  - the environment imports;
  - config and folder listing work;
  - `check` returns "not paired";
  - the home folder is refused.
- Not verified yet: the windows, pairing and the LaunchAgent on the real Mac (MH-1).
