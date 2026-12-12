"""Stand-in for the `claude` CLI in tests: emits stream-json like `claude -p` and runs the
PermissionRequest hook from --settings exactly as Claude Code would (event JSON on stdin,
decision JSON on stdout). Scenario comes from $FAKE_SCENARIO; args and prompt are recorded."""
import json
import os
import subprocess
import sys
import time

args = sys.argv[1:]
prompt = sys.stdin.read()
with open(os.environ["FAKE_RECORD"], "w") as f:
    json.dump({"args": args, "prompt": prompt}, f)
settings = json.loads(args[args.index("--settings") + 1]) if "--settings" in args else {}
hooks = settings.get("hooks", {}).get("PermissionRequest") or [{"hooks": [{"command": "false"}]}]
hook_cmd = hooks[0]["hooks"][0]["command"]
sc = json.loads(os.environ.get("FAKE_SCENARIO", "{}"))


def emit(e):
    print(json.dumps(e), flush=True)


emit({"type": "system", "subtype": "init", "model": "claude-test", "apiKeySource": "none"})
denials = []
for c in sc.get("calls", []):
    emit({"type": "assistant", "message": {"content": [{"type": "tool_use", "name": c["tool"], "input": c["input"]}]}})
    if c.get("ask"):
        event = {"hook_event_name": "PermissionRequest", "tool_name": c["tool"], "tool_input": c["input"]}
        out = subprocess.run(hook_cmd, shell=True, input=json.dumps(event), capture_output=True, text=True,
                             timeout=60).stdout
        d = json.loads(out)["hookSpecificOutput"]["decision"]
        if d["behavior"] != "allow":
            denials.append(c["tool"])
            if d.get("interrupt"):
                emit({"type": "result", "subtype": "error_during_execution", "is_error": True, "result": "",
                      "total_cost_usd": 0.03, "permission_denials": denials})
                sys.exit(0)
    time.sleep(c.get("sleep", 0))
if sc.get("stderr"):
    print(sc["stderr"], file=sys.stderr)
if not sc.get("no_result"):
    emit({"type": "result", **sc.get("result", {"subtype": "success", "is_error": False, "total_cost_usd": 0.12,
                                                 "result": "I added README.md.\nSummary: Added a README"})})
