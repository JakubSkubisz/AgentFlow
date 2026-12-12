# ADR 0022: AI apps add notes, answers to Notion, search by meaning

- Status: accepted 2026-12-12. Follows ADR 0019 (Notion) and ADR 0020 (MCP server).

## 1. AI apps can add notes (MCP `add_thought`)
- **Off by default.** It is a second switch, under Sync Thoughts: iPhone → AI apps → "Let AI
  apps add notes" (`PUT /v0/sync/ai-notes`). It can't be on while sync is off, and turning
  sync off turns it off and deletes the server copies, added notes included.
- **The tool:**
  - `add_thought(text)`; annotations: not read-only, not destructive.
  - Its description tells the app to use it only when the person asks to save something.
  - Limits: at most 4000 characters, and 50 a day per account from all apps.
  - Each use is audited (`mcp.thought_added`).
  - Apps still can't change or delete anything.
- **Reaching the phone:**
  - The server keeps the note with `origin` (the app's registered name).
  - The phone takes it in from `GET /v0/thoughts/inbox` when the app opens, then acknowledges
    it (`POST /v0/thoughts/inbox/ack`).
  - The phone stores it as a saved note with `addedBy`. Thoughts marks it "Added by Claude".
- **Not on the watch.** The watch only shows what the person recorded.

## 2. Answers to Notion
- Notion → "Also save answers to Notion", off by default.
- When Claude or Claude Code answers, the phone saves a page with the question, then a
  "Claude's answer" or "Claude Code's report" heading and the answer.
- When the text was cleaned up, the original transcript stays under its own heading (CLAUDE.md).
- The same Notion queue and limits apply (ADR 0019).
- Type on Mac results are not saved; they are only typed text.

## 3. Search by meaning
- **Model:** `search_thoughts` uses OpenAI `text-embedding-3-small` (POST /v1/embeddings).
  - Per the official docs: $0.02 per 1M tokens, at most 8192 tokens per input.
  - `dimensions` is supported on -3 models; we use 512.
- **Normalising:** the docs don't say the vectors are unit length, so we normalise them and use
  the dot product. Measured: unit length after normalising. On dummy sentences, "what did I say
  about running" scores 0.42 against "tempo run at 5:10 pace" and 0.16 against "buy oat milk".
  The first cut-off was 0.3 (see the change below).
- **Ranking:** meaning and words together. A word match adds 0.25. Results are labelled
  **strong** (0.35 or more, or a word match) or **possible** (at least 0.12). The AI app that
  asked judges the possible ones.
- **Changed after the first hardware test (2026-12-12):** a fixed 0.3 cut-off hid the right
  note. "shopping" scored 0.17 against "buy batteries for the headlamp", while unrelated notes
  scored 0.0–0.2, so no single number separates them. "things I need to buy" scored 0.41. The
  tool description also tells the app to try concrete phrasings for broad topics.
- **Fallback:** if the service fails, search falls back to words only.
- **What is embedded:** only synced thoughts, plus their answers, and only when someone searches:
  - at most 512 per search, in batches of 128;
  - stored with a hash of the text, so a thought is embedded again when its answer arrives;
  - deleted with the thought.
- **Privacy:** this sends synced text to OpenAI, which already transcribes and cleans every
  recording. Set `AGENTFLOW_EMBEDDINGS=off` to keep word search only.
- **Still owed** before others use the server: encryption at rest and a privacy notice for
  synced thoughts. Vectors are kept in SQLite with the rows.

## Verification
- **Backend:** 107 pytest pass (*mock* embedder), including:
  - add-note opt-in, limits, inbox and ack, and switching off with sync;
  - meaning matches, re-embedding after an answer, and the word-only fallback.
- **Live embeddings call:** checked with dummy sentences (above).
- **iPhone app:** builds and is installed.
- **Hardware:** AN-1 and NS-1, pending.
