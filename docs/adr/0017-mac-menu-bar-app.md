# ADR 0017: AgentFlow for Mac, a menu-bar app

- Status: accepted. The user asked to "make it a menu bar app like sandbar" on 2026-12-12.
- Supersedes ADR 0016. The installer is gone; its setup logic stays in `agentflow_bridge.setup`.

## Decision
- **The app:** `AgentFlow.app` is a native SwiftUI `MenuBarExtra` (window style) with no Dock icon
  (`LSUIElement`).
  - Source: `mac-app/` (Swift package).
  - Build: `scripts/build-mac-app.sh <server>`.
  - It runs the helper (bridge, ADR 0009) as its **own child process**: it is no longer a
    LaunchAgent. Starting with the app is a **login item** (`SMAppService.mainApp`, on by default,
    a switch in the menu).
  - The helper stops by itself within 20 s if the app is gone (`AGENTFLOW_PARENT_PID`), so a hidden
    copy is never left running.
- **First run:** a setup window walks through the same steps as ADR 0016:
  1. Claude Code installed (opens Anthropic's install page if not);
  2. signed in (opens a Terminal window running the user's own `claude`; Anthropic's sign-in);
  3. folders (macOS folder picker);
  4. pairing code shown large, which updates by itself when the phone accepts it.
  It also takes over from the old installer's LaunchAgent if one is there.
- **Menu (Sandbar-style panel):**
  - Status: connected, Claude Code plan, or the problem.
  - The running task: agent, folder, current step, elapsed time, and "Waiting for you on the watch: …"
    during an approval.
  - Last result.
  - Folders, each with a remove button, plus Add folder…; names are kept, because Always-allowed rules
    are stored per name.
  - Switches: Type on Mac, with "Allow typing (Accessibility)…" when needed, and Start at login.
  - Pause / Resume: Pause stops the helper, so the phone sees the Mac offline.
  - Log, Remove… (stop, delete files and login item, optionally forget the pairing, app to the
    Trash), and Quit.
- **Status channel:** the helper writes `~/.agentflow/status.json` (0600, atomic) on every change
  (`agentflow_bridge/status.py`). The app reads it every 1.5 s, and only from its own child (pid
  check). Nothing in it leaves the Mac.
- **Updates:** the bundled helper carries a content hash (`VERSION`). When it differs, the app
  reinstalls the helper's files and runs `uv sync`, with its own managed Python 3.12.
- **If the server refuses the Mac's token** (removed on the phone, or expired), the helper exits with
  code 2 and the app shows a new pairing code.

## Limits
- Ad-hoc signed: it runs on the Mac that built it. Other Macs need a Developer ID ($99/year) and
  notarization.
- Apple silicon only (bundled uv).
- Type on Mac: macOS did **not** pass AgentFlow's Accessibility permission to the helper's `osascript`
  (refused with 1002 on hardware). The helper now puts the words on the clipboard and asks the app
  through `~/.agentflow/paste-request`, a 16-hex-digit nonce, honoured only within 5 s. The app
  presses ⌘V itself with CGEvent (`CGPreflightPostEventAccess`) and answers in `paste-result`. With
  no app (helper started from Terminal) it falls back to `osascript`. Verified on hardware (MH-3).
- Ad-hoc signing: every rebuild is a new app to macOS, so AgentFlow must be added to Accessibility
  again.

## Verification
- Bridge 28/28 (*mock*), including the status file (contents, mode 0600) and the config writer.
- Swift build: no warnings.
- On this Mac (*verified on hardware*, Mac only, 2026-12-12):
  - the app took over from the installer's LaunchAgent (plist removed, old helper stopped);
  - it installed the helper with its own Python;
  - the helper ran as its child: status `server ok`, Claude Code signed in (max), folder `sandbox`;
  - the pairing was kept, so no code was needed;
  - quitting the app stopped the helper within 20 s, and relaunching started it again.
- Found and fixed while testing: the first-run setup hung reading output that was going to a log file.
- Not yet checked by the user: the panel itself, a watch task shown live, Type on Mac permissions,
  and the folder add/remove buttons (MH-2).
