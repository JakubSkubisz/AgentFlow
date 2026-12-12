# ADR 0013: Transcribe with gpt-transcribe

- Status: accepted. The user asked "lets add gpt-transcribe" on 2026-12-12.
- Context: OpenAI's speech-to-text guide says `whisper-1`, `gpt-4o-transcribe` and
  `gpt-4o-mini-transcribe` "are deprecated and will shut down on February 26, 2027". The
  deprecations page names `gpt-transcribe` as the replacement for recorded audio, and
  `gpt-live-transcribe` for live audio.

## Decision
- **Model:** the server transcribes with `gpt-transcribe` on the same endpoint
  (`POST /v1/audio/transcriptions`, `response_format=json`). It is the default in `config.py`
  and `.env.example`. The model can still be changed with `AGENTFLOW_WHISPER_MODEL`.
- **Word list:** sent as gpt-transcribe's documented `keywords` (form field `keywords[]`). Each
  entry is one line with no `<`, `>`, CR or LF, and there are at most 50. The older
  "Vocabulary:" prompt is used only if an older model is configured.
- **Language:** read from the new `languages: [{"code": …}]` reply.
- `include=logprobs` and `timestamp_granularities` are not used (neither is documented for
  gpt-transcribe).

## Live check (Mac, synthetic speech with `say`, real API, 2026-12-12)
"Ask agent flow to message Kubisz about the Zorvex launch", m4a/AAC 16 kHz:

| Setup | Result | Time |
|---|---|---|
| `gpt-4o-mini-transcribe` (old) | "Ask Agent Flo to message Cubis…" | 0.56 s |
| `gpt-transcribe`, no word list | "Ask agent flow to message Cubis…" | 0.86 s |
| `gpt-transcribe` + `keywords[]` | "Ask **AgentFlow** to message **Kubisz** about the Zorvex launch." | 0.60 s |
| `gpt-transcribe` + "Vocabulary:" prompt | "…message Kubis…" | 0.64 s |

## Consequences
- **Price:** gpt-transcribe costs $0.0045 per minute (pricing page) instead of $0.003, which is
  about 50% more. A typical 10 s recording costs about $0.00075, still on the developer's key.
- **Billing:** usage now comes back as `{"type": "duration"}` instead of tokens.
- **Shutdown:** the February 26, 2027 shutdown no longer affects AgentFlow.

## On hardware (2026-12-12)
T-1 PASS: the word-list term "h14" was transcribed exactly. "AgentFlow" came out as "Asian flow" when the user spoke from farther away, so keywords improve spelling but don't guarantee it.
