#!/bin/bash
# AgentFlow Helper installer (ADR 0016). Runs inside "AgentFlow Helper Installer.app".
# Sets up the desktop bridge on this Mac: checks Claude Code is installed and signed in
# (Anthropic's own sign-in; AgentFlow never sees it), asks which folders Claude Code may
# use, pairs the Mac by code, and starts the helper at login with a LaunchAgent.
set -uo pipefail

RES="$(cd "$(dirname "$0")/../Resources" && pwd)"
SERVER="$(cat "$RES/server.txt")"
SUPPORT="$HOME/Library/Application Support/AgentFlow/Helper"
PLIST="$HOME/Library/LaunchAgents/com.agentflow.helper.plist"
LOGDIR="$HOME/Library/Logs/AgentFlow"
LOG="$LOGDIR/helper.log"
INSTALL_LOG="$LOGDIR/install.log"
CFG="$HOME/.agentflow/bridge.toml"
TOKEN="$HOME/.agentflow/bridge-token"
PY="$SUPPORT/bridge/.venv/bin/python"
LABEL="com.agentflow.helper"
TITLE="AgentFlow Helper"
mkdir -p "$LOGDIR"
exec 2>>"$INSTALL_LOG"
echo "--- $(date) installer start, server $SERVER" >&2

# ask MESSAGE BUTTON...  -> prints the button clicked ("Cancel" if cancelled)
ask() {
  osascript - "$TITLE" "$@" <<'AS'
on run argv
  set t to item 1 of argv
  set msg to item 2 of argv
  set btns to items 3 thru -1 of argv
  activate
  try
    set r to display dialog msg with title t buttons btns default button (count of btns) with icon note
    return button returned of r
  on error number -128
    return "Cancel"
  end try
end run
AS
}

say_done() { ask "$1" "OK" >/dev/null; }
fail() { ask "$1"$'\n\nDetails: '"$INSTALL_LOG" "OK" >/dev/null; exit 1; }
setup_cmd() { (cd "$SUPPORT/bridge" && "$PY" -m agentflow_bridge.setup "$@"); }
stop_helper() { launchctl bootout "gui/$(id -u)/$LABEL" >/dev/null 2>&1; }

find_claude() {
  local c
  for c in "$HOME/.local/bin/claude" /opt/homebrew/bin/claude /usr/local/bin/claude \
           "$(/bin/zsh -lc 'command -v claude' 2>/dev/null)"; do
    [[ -n "$c" && -x "$c" ]] && { echo "$c"; return 0; }
  done
  return 1
}

uninstall() {
  stop_helper
  rm -f "$PLIST"
  rm -rf "$SUPPORT"
  local r
  r=$(ask "AgentFlow Helper was removed from this Mac."$'\n\n'"Also forget this Mac's pairing and folder list? You would pair it again next time." "Keep" "Forget")
  if [[ "$r" == "Forget" ]]; then
    rm -f "$TOKEN" "$CFG" "$CFG.bak"
    say_done "Done. On your iPhone, also remove this Mac in AgentFlow → Setup → Devices."
  fi
  exit 0
}

# --- 1. Welcome / already installed ------------------------------------------------
if [[ -f "$PLIST" ]]; then
  r=$(ask "AgentFlow Helper is already installed on this Mac." "Uninstall" "Cancel" "Update")
  [[ "$r" == "Cancel" ]] && exit 0
  [[ "$r" == "Uninstall" ]] && uninstall
else
  r=$(ask "AgentFlow Helper lets your watch and iPhone use Claude Code on this Mac."$'\n\n'"It uses your own Claude Code and Claude account, so usage counts against your Claude plan or key, never AgentFlow. Claude Code only works in folders you pick." "Cancel" "Continue")
  [[ "$r" == "Cancel" ]] && exit 0
fi
if pgrep -f "python -m agentflow_bridge$" >/dev/null && ! launchctl print "gui/$(id -u)/$LABEL" >/dev/null 2>&1; then
  fail "Another AgentFlow helper is already running (started from Terminal). Close it, then open this installer again."
fi

# --- 2. Claude Code installed and signed in ------------------------------------------
while ! CLAUDE="$(find_claude)"; do
  r=$(ask "Claude Code isn't installed on this Mac yet."$'\n\n'"Install it with Anthropic's instructions (they open in your browser), then come back and click Check again." "Cancel" "Open instructions" "Check again")
  [[ "$r" == "Cancel" ]] && exit 0
  [[ "$r" == "Open instructions" ]] && open "https://code.claude.com/docs/en/setup"
done
echo "claude: $CLAUDE" >&2
while ! "$CLAUDE" auth status --json 2>/dev/null | grep -q '"loggedIn": *true'; do
  r=$(ask "Sign in to Claude Code with your Claude account."$'\n\n'"Click Open Terminal: Claude Code starts and shows Anthropic's sign-in. When you're signed in, close that window and click Check again." "Cancel" "Open Terminal" "Check again")
  [[ "$r" == "Cancel" ]] && exit 0
  if [[ "$r" == "Open Terminal" ]]; then
    osascript - "$CLAUDE" <<'AS' >/dev/null
on run argv
  tell application "Terminal"
    activate
    do script quoted form of (item 1 of argv)
  end tell
end run
AS
  fi
done

# --- 3. Install the helper's files ------------------------------------------------------
stop_helper
osascript -e 'display notification "Setting up. This takes about a minute the first time." with title "AgentFlow Helper"'
mkdir -p "$SUPPORT/bin"
rm -rf "$SUPPORT/bridge/agentflow_bridge"
ditto "$RES/bridge" "$SUPPORT/bridge" >&2 || fail "Couldn't copy the helper's files."
cp "$RES/uv" "$SUPPORT/bin/uv" && chmod 755 "$SUPPORT/bin/uv"
export UV_PYTHON_INSTALL_DIR="$SUPPORT/python" UV_CACHE_DIR="$SUPPORT/cache"
"$SUPPORT/bin/uv" sync --project "$SUPPORT/bridge" --frozen --no-dev --managed-python --python 3.12 >&2 \
  || fail "Setup couldn't download what it needs. Check your internet connection and try again."
rm -rf "$SUPPORT/cache"

# --- 4. Folders Claude Code may use ----------------------------------------------------
pick=yes
if [[ -f "$CFG" ]] && current="$(setup_cmd folders 2>/dev/null)"; then
  r=$(ask "Claude Code may work in these folders:"$'\n\n'"$current" "Change" "Keep")
  [[ "$r" == "Keep" ]] && pick=no
fi
if [[ "$pick" == no ]]; then
  names="$(setup_cmd config --server "$SERVER" --claude "$CLAUDE")" || fail "Couldn't update the settings."
else
  while true; do
    folders="$(osascript <<'AS'
activate
try
  set fs to choose folder with prompt "Pick the project folders Claude Code may work in (hold ⌘ to pick several). It can't touch anything else." with multiple selections allowed
on error number -128
  return ""
end try
set out to ""
repeat with f in fs
  set out to out & POSIX path of f & linefeed
end repeat
return out
AS
)"
    [[ -z "$folders" ]] && exit 0
    args=()
    while IFS= read -r f; do [[ -n "$f" ]] && args+=("$f"); done <<<"$folders"
    if names="$(setup_cmd config --server "$SERVER" --claude "$CLAUDE" "${args[@]}" 2>"$LOGDIR/config.err")"; then
      break
    fi
    ask "$(cat "$LOGDIR/config.err")" "Pick again" >/dev/null
  done
fi

# --- 5. Pair this Mac with the user's AgentFlow account --------------------------------
setup_cmd check; rc=$?
[[ $rc -eq 3 ]] && fail "Can't reach the AgentFlow server. Check your internet connection and try again."
if [[ $rc -ne 0 ]]; then
  codefile="$(mktemp -t agentflow-code)"; : >"$codefile"
  setup_cmd pair "$codefile" & pairpid=$!
  for _ in $(seq 1 40); do [[ -s "$codefile" ]] && break; kill -0 $pairpid 2>/dev/null || break; sleep 0.5; done
  code="$(cat "$codefile")"
  [[ -z "$code" ]] && { kill $pairpid 2>/dev/null; fail "Couldn't get a pairing code from the AgentFlow server."; }
  pretty="${code:0:3} ${code:3:3}"
  ask "On your iPhone open AgentFlow → Setup → Devices → Add a watch or Mac, and enter:"$'\n\n'"        $pretty"$'\n\n'"This window closes by itself when it's done." "Cancel" >/dev/null & dlgpid=$!
  while kill -0 $pairpid 2>/dev/null; do
    if ! kill -0 $dlgpid 2>/dev/null; then kill $pairpid 2>/dev/null; rm -f "$codefile"; exit 0; fi
    sleep 0.5
  done
  wait $pairpid; paired=$?
  kill $dlgpid 2>/dev/null; pkill -f "display dialog.*$pretty" 2>/dev/null
  rm -f "$codefile"
  [[ $paired -ne 0 ]] && fail "The code expired before it was entered. Open the installer again for a new code."
fi

# --- 6. Start at login ----------------------------------------------------------------
mkdir -p "$(dirname "$PLIST")"
cat >"$PLIST" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key><array>
    <string>$PY</string><string>-m</string><string>agentflow_bridge</string>
  </array>
  <key>WorkingDirectory</key><string>$SUPPORT/bridge</string>
  <key>EnvironmentVariables</key><dict>
    <key>PATH</key><string>$(dirname "$CLAUDE"):/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin</string>
  </dict>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><dict><key>SuccessfulExit</key><false/></dict>
  <key>ThrottleInterval</key><integer>30</integer>
  <key>StandardOutPath</key><string>$LOG</string>
  <key>StandardErrorPath</key><string>$LOG</string>
</dict></plist>
PL
launchctl bootstrap "gui/$(id -u)" "$PLIST" >&2 || fail "Couldn't start the helper."
for _ in $(seq 1 20); do grep -q "bridge up" "$LOG" 2>/dev/null && break; sleep 0.5; done
tail -n 30 "$LOG" | grep -q "bridge up" || fail "The helper didn't start. Its log is in $LOG"

say_done "AgentFlow Helper is running and starts by itself when you log in."$'\n\n'"Claude Code may use: ${names//$'\n'/, }"$'\n\n'"Ask Claude Code from your watch to try it. For Type on Mac, macOS may ask you to allow AgentFlow in Privacy & Security → Accessibility."
echo "--- $(date) installer done" >&2
