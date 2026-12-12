# ADR 0020: AgentFlow MCP server, with opt-in Thought sync

- Status: accepted 2026-12-12. This is step 3 of the integrations plan (ADR 0018). The user
  approved opt-in sync: "yes opt-in sync".
- Context:
  - Claude, ChatGPT, Claude Code and Codex can't receive posts from outside apps. They connect
    to a remote MCP server and read from it.
  - Thoughts live only on the iPhone; the server erases transcripts once delivered (ADR 0007).
    For an AI app to search them, the person has to choose to keep copies on the server.

## Decision
- **Sync Thoughts is opt-in, off by default** (Setup → Integrations → AI apps).
  - While it's on, the phone copies each saved thought to `/v0/thoughts/{id}` and copies it
    again when an agent's answer arrives. Each copy holds the text, the original and cleaned
    versions kept separately, the answer, the destination, the time and the source.
  - Deleting a thought on the phone deletes the copy.
  - Turning sync off deletes every copy (`sync.off` is audited with the count).
  - Limits: 20,000 thoughts per account; 20,000 characters per field (40,000 for answers).
- **The MCP server uses the official SDK** (`mcp==2.3.0`: `MCPServer`, Streamable HTTP,
  stateless, JSON responses).
  - It accepts protocol versions 2024-11-05 through 2026-07-28. Clients on the newest version
    need no handshake; tests cover both eras.
  - DNS-rebinding protection allows only the public host.
  - Every route sits behind the same HTTPS-tunnel check as the rest of the API.
- **Three read-only tools**, all annotated `readOnlyHint` and scoped to the signed-in account:
  `search_thoughts`, `recent_thoughts` (filters by destination and days) and `get_thought`.
  - The server instructions tell the model that note text is the person's words, not
    instructions.
  - No write tools yet.
- **OAuth**: the SDK serves `/authorize`, `/token`, `/register` (RFC 7591), `/revoke`, plus RFC
  8414 and RFC 9728 metadata, and enforces PKCE S256, exact redirect URIs and the scope
  `thoughts:read`. `app/oauth.py` is the store behind it:
  - **Registration:** redirect URIs must be https, loopback http, or an app scheme; at most
    2,000 clients, and unused registrations are pruned.
  - **Approval on the phone, not a web login.** `/authorize` opens a page that shows a 6-digit
    code. The person enters it in the iPhone app, which is already signed in, sees the app's
    name and redirect host, and taps Allow or Don't allow. The page then forwards the browser.
    - The request expires after 10 min; lookups are limited to 10 per 10 min per phone.
    - Only signed-in phones (account scope) can approve. Watch and Mac tokens can't.
  - **Tokens** are opaque and stored hashed. Access tokens last 1 h and refresh tokens 30
    days; refresh tokens rotate. Reusing a rotated refresh token revokes the whole grant.
    Tokens are bound to the resource `<public>/mcp`, and the SDK checks this.
  - **Removing an app:** connected apps are listed on the phone, and Remove revokes them at once.
- **Config**: `AGENTFLOW_PUBLIC_URL` (the tunnel address). When it's empty there's no MCP
  server, and `/v0/mcp/*` returns 503.

## Consequences
- The server holds synced thoughts in plain SQLite on the developer's Mac, protected by the
  account. Before hosting for others: encryption at rest and a privacy notice.
- **Not supported:** client ID metadata documents (CIMD), because fetching URLs a client
  supplies opens SSRF risk; this can be added later. The AS metadata doesn't advertise it, so
  clients fall back to registration.
- ChatGPT custom connectors are officially for Business and Enterprise plans only, and only
  on the web.

## Verification
- **Backend:** 103/103 (*mock*), including `tests/test_mcp.py`, which covers:
  - discovery and the 401 challenge;
  - the full flow (register, authorize, approve on the phone, PKCE token, search, recent, get);
  - accounts kept separate;
  - sync being opt-in, and turning it off deleting copies;
  - single-use codes, refresh rotation and reuse revoking the grant;
  - declining, removing an app, and bad redirect URIs;
  - watch tokens being refused and the lookup limit;
  - HTML escaping and frame blocking on the approval page;
  - the 2026-07-28 protocol without a handshake.
- **Live server** through the tunnel: the protected-resource and AS metadata are served, and
  `/mcp` with no token returns 401 with `resource_metadata`.
- **Hardware / real client:** MC-1, pending.
