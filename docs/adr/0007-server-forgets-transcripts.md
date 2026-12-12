# ADR 0007 — The server forgets transcripts once the phone has them

- Status: accepted (the user approved on 2026-12-12)
- Context:
  - AgentFlow is meant to become an app other people use.
  - The Thoughts library lives on the phone (ADR 0004).
  - The server kept every transcript in its database indefinitely, which is the bigger privacy exposure. Backend sync of Thoughts is deferred for the same reason.

## Decision
- **The phone acknowledges each transcript.** After the phone has stored a transcript, it calls `POST /v0/recordings/{id}/ack`.
- **The server then erases the text.** It sets `transcript_raw` to NULL, stamps `transcript_erased_at` and writes an audit row.
  - It keeps only metadata: status, length, sizes and timings.
- **Safety net:** text that is never acknowledged (for example, the app was closed at the wrong moment) is erased after 24 h.
  - Configurable with `AGENTFLOW_TRANSCRIPT_RETENTION_HOURS`.
  - Runs at most every 10 minutes, alongside uploads.
- **Retries stay safe.**
  - Erasure only happens after the phone has the text.
  - If a late retry finds a recording whose text is already erased (`transcript_erased: true`), the phone re-uploads its clip as a new recording.
- **Thoughts are not synced to the backend for now.** If sync comes, it is opt-in, ideally end-to-end encrypted.

- **Secure delete:** SQLite runs with `PRAGMA secure_delete = ON`, so erased text and deleted audio chunks are overwritten with zeros rather than left in free pages.
- **Existing data:** at the user's request (2026-12-12), all 46 transcripts from earlier testing were erased at once with `scripts/agentflow-admin.sh purge-transcripts 0`. Afterwards, no transcript text remained in the database file.

## Consequences
- The server holds no long-term record of what users said. Audio was already deleted after transcription.
- The admin `recordings` command shows `null` transcripts for erased rows.
- Validation evidence lives in `docs/TECHNICAL_VALIDATION.md` (scripted phrases only), not in the server database.
- The transcription provider (OpenAI) still receives the audio. That belongs in a privacy notice before anyone else uses the app.
