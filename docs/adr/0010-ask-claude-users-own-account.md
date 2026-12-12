# ADR 0010: Ask Claude uses the user's own Claude, chosen at onboarding

- Status: accepted. On 2026-12-12 the user asked: "move ask claude to my max plan too and when onboarding you can choose to setup what option through max plan or api".
- Context:
  - ADR 0008 answered Ask Claude on the server with the developer's Console credential, so the developer paid for every user's questions.
  - ADR 0009 already runs Claude Code in the user's own Claude Code on their Mac.

## Decision
- **First run on the phone asks "Use Claude through: Claude plan / API key"** (`ClaudeSetupView`). It can be changed later under Setup → Claude.
- **Claude plan:**
  - The phone creates the task on the server as before.
  - With `AGENTFLOW_AGENT=bridge`, now the production default, the server never calls Claude. The task waits for the user's desktop bridge.
  - The bridge answers with the user's own Claude Code (`claude -p`), signed in with their Pro/Max plan:
    - `--tools ""`: no tools at all;
    - `--restricted`, `--strict-mcp-config`, `--no-session-persistence`;
    - an empty private temp folder;
    - `--effort low`;
    - `--json-schema {watch, answer}`: a short watch line and the full Markdown answer;
    - $0.25 cap, 120 s timeout.
  - If the Mac is offline, the server returns 503 and the phone says "Your Mac isn't connected".
- **API key:**
  - The user pastes their own Anthropic API key. It is checked with `GET /v1/models`, which uses no tokens, and stored only in the iPhone Keychain (this device only, readable after first unlock).
  - The phone calls `POST /v1/messages` directly (`claude-opus-5-5`, effort low, structured output, server-side fallbacks). Swift has no official SDK, so this is the documented raw HTTP request.
  - The key and the question never reach the AgentFlow server.
  - The phone checks `stop_reason` for refusal and max_tokens, and reads text after the last fallback block.
- **Claude Code requests always run on the user's Mac** (ADR 0009), whichever option is chosen.
- **The server's own Claude credential** (`AGENTFLOW_AGENT=claude`) remains only for developer testing.

## Consequences
- The developer pays nothing for Claude for any user. The one remaining developer cost is Whisper transcription, which is next: on-device speech recognition.
- A plan user needs their Mac on and the bridge running to ask questions.
- Phone-only API-key users get answers without a Mac, but Claude Code still needs one.
- A quick question on the plan path takes about 3–4 s at Claude Code; measured 3.3 s on 2026-12-12, Mac only.

## Verification
- Backend 58/58 tests, bridge 16/16 tests (*mock*).
- iOS onboarding screen checked in the simulator (*simulator only*).
- Plan path through the watch: **PASS, verified on hardware 2026-12-12** (ASK-2: 2.9 s, billed to the user's Max plan).
- API-key path (ASK-3): pending; it needs the user's own key.
