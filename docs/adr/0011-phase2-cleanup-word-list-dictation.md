# ADR 0011: Phase 2: transcript cleanup, personal word list, typing on the Mac

- Status: accepted. The user started Phase 2 on 2026-12-12 ("lets work on phase 2") and chose:
  - cleanup by **OpenAI on the developer's key**, knowing it adds a second AI provider for text;
  - send the **cleaned text, shown first** on the watch;
  - the **personal word list** and **Dictate into the Mac** extras.
- Context:
  - `CLAUDE.md`: "Original transcript is kept separate from any cleaned text; cleanup must never silently change intent."
  - Transcription already runs on the developer's OpenAI key; the user kept it there on 2026-12-12.

## Decision
- **Cleanup on the server, right after transcription** (`app/cleanup.py`):
  - OpenAI Chat Completions with Structured Outputs `{cleaned}`.
  - Model `gpt-6-luna`, the cheapest text model on OpenAI's pricing page on 2026-12-12 ($0.10 / $0.50 per 1M tokens). Measured live: about 2 s and about $0.00005 per cleanup.
  - Set with `AGENTFLOW_CLEANUP` (`openai` | `mock` | `off`) and `AGENTFLOW_CLEANUP_MODEL`.
  - The prompt only tidies (fillers, stutters, punctuation, clear mis-hearings) and treats the transcript as data.
- **The original transcript is never changed.**
  - The tidied copy is stored separately (`recordings.cleaned_text`) and returned as `cleaned` next to `transcript`.
  - Both are erased on ack (ADR 0007).
- **Guard against changed intent** (`cleanup.guard`). A cleanup is dropped and the original stands (`cleanup: "rejected"`) if any of these hold:
  - numbers differ;
  - length changes a lot;
  - a non-filler word is removed;
  - a word is added that wasn't spoken;
  - a word is replaced by one that isn't a respelling. "garmen" → "Garmin" and "agent flow" → "AgentFlow" pass; "delete" → "keep" fails.
  - A failed cleanup never fails the recording.
- **The user sees what will be sent.**
  - Review on the watch shows the cleaned text, labelled "Cleaned up" instead of "You said".
  - Ask sends that text.
  - Thoughts shows "Cleaned up" and "Exactly as you said it".
- **Personal word list:**
  - Up to 50 terms of up to 40 characters, kept on the phone (Setup → Word list).
  - Sent with each recording (`vocabulary`). It is passed to transcription as the documented `prompt` ("Vocabulary: …", at most 600 characters) and to cleanup.
  - The server erases it with the transcript.
- **Type on Mac:** a third choice in the watch's "Send to" list.
  - The phone creates a `dictate` task.
  - The server always routes it to the user's bridge, returning 503 if the Mac is offline.
  - The bridge joins the text into one line, copies it with `pbcopy` and pastes with Cmd+V through System Events (`osascript`). Return is never pressed, so dictating into a terminal can't run anything.
  - Without the Accessibility permission the words stay on the clipboard, and the watch says "Copied on Mac. Press ⌘V".
  - It can be turned off with `dictation = false` in `bridge.toml`.
  - No Claude is involved.

## Consequences
- A second AI provider (OpenAI) now writes text. Claude remains the only agent.
- Cleanup adds about 2 s before Review.
- Each recording costs the developer about $0.0015 for transcription plus about $0.00005 for cleanup.
- OpenAI shuts down `gpt-4o-mini-transcribe` on 2027-02-26 (speech-to-text guide); its replacement is `gpt-transcribe`. A follow-up is needed before then.

## Verification
- Backend 66/66 tests, 8 of them for cleanup and dictation; bridge 20/20 (*mock*).
- Live OpenAI cleanup call from the Mac: "um so uh can you ask agent flow to like set a timer for 10 minutes on my garmen" → "Can you ask AgentFlow to set a timer for 10 minutes on my Garmin?" (1.96 s).
- On the watch: **PASS, verified on hardware 2026-12-12** (P2-1 cleanup + word list; P2-2 Type on Mac).
