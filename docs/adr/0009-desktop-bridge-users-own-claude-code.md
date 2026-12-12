# ADR 0009: Claude Code tasks run in the user's own Claude Code, on the user's Mac

- Status: accepted. The user asked for Phase 4 on 2026-12-12 ("lets work on phase 4") and chose a sandbox folder, "Read and edit files" and a $1 cap per task. They then asked that each user bring their own Claude plan or API key so the developer pays no model costs, and chose "do 2 first" (this design) after the research below.
- Context:
  - Research on 2026-12-12 (Anthropic docs, Sandbar, pricing), summarized here.
  - Anthropic's Claude Code legal page (https://code.claude.com/docs/en/legal-and-compliance) says, quoted exactly:
    - Third-party developers may not "offer Claude.ai login into their own applications" or "route requests through Free, Pro, Max, or Ultra plan credentials on behalf of their users", and "may not collect, store, or intermediate Claude.ai credentials or session tokens".
    - That does not stop "an end user from signing in to the unmodified Claude Code binary with their own Claude subscription".
    - A product may run Claude Code if "The Claude Code binary must not be modified" and "Each end user must authenticate with their own Anthropic API key, Claude subscription plan credentials" (or Bedrock/Vertex/Foundry), "billed directly to the end user".
    - "Anthropic reserves the right to take measures to enforce these restrictions and may do so without prior notice."
  - The Agent SDK overview adds that, unless previously approved, third parties may not offer claude.ai login for agents built on the Agent SDK. The first Phase 4 build used the Agent SDK, so it could only use Console credentials.
  - Sandbar Stream's MCP connector does use the user's own plan, but only when the user opens Claude and asks; its webhook leaves the model bill to whoever receives it. Neither starts work from a spoken request on the user's own plan.

## Decision
- **The bridge drives the user's own, unmodified `claude` CLI.**
  - The user installs Claude Code and signs in through Anthropic's own flow (`claude`), with a Pro/Max plan or their own API key.
  - AgentFlow never sees, stores or passes on a Claude credential. Usage is billed to the user. The developer pays nothing.
  - The bridge finds `claude` on PATH or in the usual install places, or at `claude_path` in `~/.agentflow/bridge.toml`.
  - At startup it logs whether the user is signed in, and the auth method and plan type; personal fields are not logged.
- **One task = one `claude -p` run** in an allowlisted folder:
  - `--output-format stream-json --verbose`;
  - `--permission-mode acceptEdits`: file edits in the folder run freely, as the user chose;
  - `--restricted`, which does three things:
    - the user's own settings and allow rules are not loaded, so they can't skip the watch;
    - file tools are confined to the folder;
    - `bypassPermissions` is refused;
  - `--tools Read,Edit,Write,Glob,Grep,Bash`;
  - `--strict-mcp-config`: no MCP servers or connectors;
  - `--no-session-persistence`: no transcript is left in `~/.claude/projects`;
  - `--max-turns 40`, `--max-budget-usd 1`, 15-minute timeout;
  - `--model` only if set in the bridge config (default: the user's own Claude Code default);
  - the prompt is sent on stdin, so it can never be read as a flag.
- **Permission prompts go to the watch through Claude Code's documented `PermissionRequest` hook**, never bypassed:
  - The hook is set through `--settings`. `hook.py` (standard library only) passes the prompt to the bridge over a Unix socket in a private (0700) temp folder.
  - The bridge relays it to the server, which shows it on the watch, and waits.
  - Prompts are asked one at a time.
  - Allow → `{"behavior":"allow"}`. Deny, expiry (120 s), cancel or any error → `{"behavior":"deny","interrupt":true}`. The hook fails closed.
  - Deny rules (`sudo`, `git push`, `rm -rf /*`, `curl … | sh`) always apply, whatever the user taps.
  - Approvals are never automated. Only the person decides, on the watch.
- **Cancel** from the watch ends the `claude` process. Timeout and errors end it too (terminate, then kill after 5 s).
- **The Agent SDK path was removed** (`credentials.py`, the `claude-agent-sdk` dependency). The server, phone, watch and approval flow are unchanged.

## Consequences
- Each user needs a Mac with Claude Code installed and signed in. A Pro/Max plan works, and so does an API key.
- The `$1` cap is Claude Code's own estimate. On a subscription it limits how much plan usage one task can take.
- Before a public launch, ask Anthropic to confirm this design.
- Still on the developer's accounts, and next to move off them:
  - Ask Claude (the server's Console sign-in);
  - Whisper transcription (OpenAI key).
  - Planned: speech-to-text on the iPhone, and quick questions through the user's own Claude Code or key.
- Later, a remote MCP connector could let users read their Thoughts inside their own Claude app, as Sandbar does.

## Verification
- Bridge tests: 15/15, *mock*. A fake `claude` executable runs the real hook script through the real socket relay.
- Live run with the user's Claude Code (Max plan) and an approval on the watch: **PASS, verified on hardware 2026-12-12** (TECHNICAL_VALIDATION, CC-1).
