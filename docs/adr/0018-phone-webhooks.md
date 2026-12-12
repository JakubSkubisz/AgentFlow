# ADR 0018: Webhooks, sent by the phone

- Status: accepted 2026-12-12. This is step 1 of the integrations plan the user approved
  ("opt-in sync, phone webhooks, that order is fine"):
  1. webhooks;
  2. Notion;
  3. MCP server, with opt-in Thought sync;
  4. voice routing;
  5. Granola.
- Context: Sandbar connects to other tools in three ways: a hosted MCP server, one webhook sent
  from the iPhone (HMAC-signed, no retries), and Universal Dictation. Its help center has no
  native Notion, Slack or similar integrations; Slack, Zapier and n8n all go through the webhook.

## Decision
- **Who sends:** the **iPhone** sends deliveries, never the AgentFlow server, so the server never
  stores what the user said. This is the user's choice.
- **Setup:** in Setup → Integrations → Webhook. The address must be `https://` on a real host name.
  Redirects are refused, so what the user said can't be forwarded elsewhere. The address and the
  signing secret are kept in the Keychain.
- **Events, each with its own switch:**
  - `thought.saved` — sent when the user chooses Save or Ask at Review, or when a capture that
    waited for signal is transcribed later. The data includes `destination`: `note`, `claude`,
    `claude_code` or `mac`.
  - `agent.result` — sent when an answer arrives or an ask fails (`ok`, `result` or `error`,
    `model`, `cost_usd`).
  - `test`, from the "Send a test" button.
- **Payload:** `{type, timestamp, data, text}`.
  - `data` holds `thought_id`, `created_at`, `source`, `duration_s`, `destination`, `text`, and
    `original` and `cleaned` kept separately (CLAUDE.md).
  - The top-level `text` is a readable line, so a Slack incoming webhook can show it as is.
- **Signing (Standard Webhooks):**
  - Headers `webhook-id`, `webhook-timestamp` and `webhook-signature: v1,<base64 HMAC-SHA256>` over
    `id.timestamp.body`.
  - The secret is `whsec_` plus 24 random bytes, made on the phone. It can be shown, copied or
    replaced.
  - The `webhook-id` stays the same across retries, so receivers can drop duplicates.
- **Retries:**
  - Retried on no connection, 408, 429 and 5xx: up to 8 tries, waiting 30 s, 2 min, 10 min,
    30 min, 2 h, 6 h and 12 h.
  - Any other 4xx, or a redirect, is not retried.
  - The queue holds at most 100 deliveries, each kept 3 days at most. It's a file protected
    until first unlock and excluded from backups.
  - The queue is resent when the app opens and when the network comes back.
- **Demo mode** never sends anything.
- **Testing aid:** `POST /v0/dev/webhook-test` on the backend. It is off unless
  `AGENTFLOW_DEV_WEBHOOK_INBOX=1`, stores nothing, and logs only the delivery's shape, never the
  words.

## Consequences
- Deliveries happen only while iOS lets the app run: right away when the app is open or running
  for the watch, and otherwise when it is next opened.
- No Bluetooth or server dependency: a webhook works even if the AgentFlow server is down (for
  example, for a queued capture once it has been transcribed).

## Verification
- **Signatures (*mock*):** the Swift signing code reproduces the spec's example
  (`v1,g0hM9SsE…1OE=`). The official `standardwebhooks` Python library verifies a Swift-made
  signature over a non-ASCII body.
- **Server:** backend 86/86, including the test receiver: off by default, and it logs no words.
- **iPhone:** the build succeeds.
- **Hardware:** WH-1 PASS. The test, saved-thought, ask and result deliveries all reached the dev receiver.
