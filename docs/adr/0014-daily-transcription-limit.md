# ADR 0014: Daily speech-to-text limit per account

- Status: accepted. The user asked "add the daily transcription limit per account" on 2026-12-12.
- Context: every account's recordings are transcribed on the developer's OpenAI key (ADR 0013,
  `gpt-transcribe` at $0.0045 per minute). With open sign-up (ADR 0012), one account could run up
  the bill.

## Decision
- **Allowance:** each account gets **30 minutes of transcribed audio per rolling 24 hours**, about
  $0.14 a day at most. Set it with `AGENTFLOW_DAILY_TRANSCRIBE_MINUTES`; `0` means no limit.
- **What counts:** the server-measured `duration_s` of completed recordings from every device in the
  account. Devices without an account are counted per device.
- **Where it is checked:**
  - when a new recording is created;
  - again just before transcription, so parallel uploads can't slip past.
- **Over the limit:**
  - The server returns 429 `{"code": "daily_limit", "used_minutes", "limit_minutes"}`.
  - A recording caught at the second check stays `uploading` with its chunks, so it can be retried.
  - A recording that started under the limit may finish; it is at most 60 s.
- **On the phone:**
  - A daily-limit error is not retried automatically. The capture stays on the phone, marked
    "Daily speech limit reached. Saved on your phone: tap Retry later."
  - The watch shows the same message.
  - Setup → Devices shows "x of 30 minutes used in the last 24 hours" (`GET /v0/account`
    → `transcription`).
- **Cleanup:** cleanup (`gpt-6-luna`, about $0.00005 a call) is not counted separately. It runs only
  on recordings that were transcribed.

## Consequences
- **Worst case per account:** about $0.135 a day of transcription, or about $4 a month.
- **Single process:** the limit relies on the database, not in-memory state, so it survives restarts.

## Verification
- Backend: 84/84 tests (*mock*), including 4 for this limit:
  - the allowance is shared across an account's devices, leaves other accounts alone, and frees up
    after 24 hours;
  - an upload caught at the second check is kept for a retry;
  - `0` means no limit;
  - devices without an account are limited per device.
- Hardware: the usage meter (on the phone).
