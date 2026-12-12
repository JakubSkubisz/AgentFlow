# ADR 0019: Connect Notion

- Status: accepted 2026-12-12. Step 2 of the integrations plan (ADR 0018).
- Context: Notion supports public OAuth connections. Anyone can authorize one with no review
  ("Marketplace submission or review is not required", developers.notion.com/docs/authorization).
  - The code exchange needs the client secret, which must never be in the iPhone app.
  - API facts used: `POST /v1/oauth/token` with HTTP Basic auth; `grant_type` is `authorization_code`
    or `refresh_token`, and a refresh returns a new refresh token too. `POST /v1/search` with
    `filter {property: object, value: page}`. `POST /v1/pages` with `parent.page_id`. Limits:
    2000 characters per text item, 100 blocks per request. A 429 carries `Retry-After`.
    `Notion-Version: 2026-12-01`.

## Decision
- **The server only does the OAuth steps that need the secret**:
  1. `start` (signed-in phone only): makes a single-use `state` tied to that phone, valid 10 min.
  2. `callback`: exchanges the code, then sends the browser to
     `agentflow://notion?handoff=…`. The handoff is single-use, valid 5 min, and held only in
     memory.
  3. `claim`: the same phone collects its tokens.
  4. `refresh`: renews the tokens.

  The server never stores or logs tokens.
- **The phone keeps the tokens in its Keychain and creates the pages itself**, so the AgentFlow
  server never sees what is saved (as with the webhooks).
- **Capabilities:** Read content (to list the pages the user shared) and Insert content. No
  Update, no comments, no user information.
- **Page format:**
  - Title: the first line, cut at 80 characters.
  - Body: the text, in paragraphs of up to 1900 characters.
  - When cleanup changed the text, the original transcript follows under "Original (as
    transcribed)" (CLAUDE.md: originals kept separately).
  - A grey footer line gives the date and source.
- **Where pages go:** under one page the user picks in Setup → Integrations → Notion.
- **Watch:** "Notion" is a fourth choice in Send to. The phone replies "Saved to Notion" (or
  "Saved on your phone…" when queued, or the reason it failed).
- **Also save notes to Notion:** a switch, off by default.
- **Retries:** the same bounds as webhooks (8 tries, about a day of backoff, 100 queued, kept
  3 days). `Retry-After` is honoured. On 401 the phone refreshes once; 403 or 404 means pick
  the page again.
- **Config:** `NOTION_CLIENT_ID` and `NOTION_CLIENT_SECRET` in `backend/.env` (gitignored). The
  secret is hidden from the Settings printout. With no keys, `start` returns 503.

## Verification
- Backend 92/92 (*mock*). The Notion endpoint is a mock transport. Tests cover: tokens handed
  over once, single-use state, other devices and watch tokens refused, declined, unknown and
  failed sign-ins, refresh, the limit of 5 pending sign-ins, and off without keys.
- iPhone and watch builds succeed.
- Hardware: NO-1 PASS. Connected twice; the watch's Send to → Notion saved a page.
- Request log: uvicorn's access log hides the callback's query (`app/logredact.py`), so OAuth codes are never written.
