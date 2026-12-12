# ADR 0012: Phase 5: accounts, email sign-in, device management, token rotation, risky commands

- Status: accepted. The user started Phase 5 on 2026-12-12 ("lets work on phase 5"). They asked
  how Sandbar's Stream ring runs its service: one company cloud that people sign into from the phone
  app, with no server of their own. They chose:
  - **email code** sign-in;
  - a **risky-command option in the app**, with an **"are you sure"** confirmation;
  - a **devices list on the phone**;
  - **Always allow on the watch**.
- Context:
  - Until now one operator owned the server. Devices were confirmed by typing `pair-confirm` on the
    Mac, and every device could see every task.
  - `docs/SECURITY.md` listed per-user accounts, token rotation and confirmation of risky actions as
    Phase 5 gaps.

## Decision
- **One shared server; everything belongs to an account.**
  - A device (phone, watch, Mac) carries `account_id`.
  - Tasks are reached through the device that created them.
  - The bridge claims, sees and answers only its own account's tasks. Liveness and folders are kept
    per account.
  - Always-allow rules are per account.
  - Another account's ids return 404.
- **Email sign-in on the phone** (`/v0/auth/email/start`, `/verify`):
  - The code is 6 digits, stored hashed with the email hash, single use, valid for 10 minutes, with
    5 tries.
  - Only the newest code works. Limits: 3 codes per address per 10 minutes, and 10 sign-in calls per
    minute per IP.
  - `start` always answers `{"sent": true}`, so it doesn't reveal whether an account exists.
  - **The address itself is never stored**, only SHA-256(pepper + address). The audit log keeps only
    the first 12 hex characters of that hash.
  - Signing in gives the phone a token with `account:manage` in addition to the usual scopes.
- **Sending the code:**
  - `AGENTFLOW_MAILER=resend` uses Resend's documented `POST https://api.resend.com/emails`. Resend
    needs a verified sending domain.
  - Until that is set up, `mock` writes the code to the server log, labelled `[MOCK]`.
- **Moving from the old setup:** a phone that still holds a pre-account token sends it when it signs in.
  - That phone's earlier devices (the watch and the Mac) join the new account.
  - The old phone token is revoked.
  - This happens only for a caller with a valid pre-account token.
- **Adding devices from the phone** (`/v0/pairing/confirm`):
  - The watch (Settings → Watch pairing) and the Mac (`scripts/pair-mac.sh`) show the existing 6-digit
    pairing code. The user types it into the phone at Setup → Devices.
  - Claiming still needs the requesting device's secret.
  - A Mac gets a `bridge:run` token valid for 90 days. Pairing a new Mac replaces the account's earlier
    Mac.
  - The server CLI `pair-confirm` stays for the operator.
- **Devices list:** Setup → Devices shows the account's phone(s), watch(es) and Mac. Remove (with a
  confirmation) revokes the device's tokens at once.
- **Token rotation** (`/v0/tokens/rotate`):
  - Returns a new token with the same scopes. The old one keeps working for 5 more minutes, then stops.
  - The phone rotates weekly. The bridge rotates when its token file is 30 days old.
  - The watch's own token is only used for direct uploads (Track A), so it isn't rotated yet.
- **Risky commands** (`app/risk.py`):
  - Covered: deleting or moving files, overwriting with `>`, git push / reset / clean / rebase and
    forced or hard flags, sudo, chmod and chown, kill, downloading and piping into a shell, ssh and
    scp, dropping tables, publishing packages. Any non-read tool that reaches the watch (edits inside
    the folder are already allowed) also counts.
  - The list is deliberately broad: a false alarm costs one extra press.
  - The phone's Setup → Risky commands has two choices:
    - **Ask "Are you sure?" on the watch** (default): after Allow and Confirm, the watch shows a red
      "Are you sure?" with the command, and "Yes, run" or "No". The server refuses a risky allow
      without `sure: true` (409 `confirm_risky`), so the check can't be skipped by an outdated watch.
    - **Never allow from the watch**: the server marks the prompt `blocked` at once, and Claude Code is
      told to stop and say what it would have run.
- **Always allow:**
  - Offered only for one exact, plain, non-risky Bash command: no `*`, `;`, `&`, `|`, `$`, quotes,
    parentheses or redirects, and at most 200 characters.
  - It applies only in one project folder.
  - The person chooses it on the watch: the Down button or the "Always" pill, then confirm.
  - It is stored on the server and listed in Setup → Always-allowed commands, where it can be removed.
  - The bridge passes it to the user's Claude Code as a native `permissions.allow` rule
    (`Bash(<exact command>)`), checking the shape again on the Mac. Claude Code's deny rules still
    take precedence.
  - Never offered for risky commands (422 `always_not_offered`).
  - These are rules the user sets on purpose, through Claude Code's own permission system. Nothing
    approves prompts automatically, and no permission prompt is bypassed.
- **File commands always ask** (found in P5-3 on hardware): `acceptEdits` auto-approves `rm`, `rmdir`, `mv`, `cp`, `mkdir`, `touch` and `sed` inside the folder (Claude Code docs, permission modes), so the first watch test deleted `hello.py` with no prompt. The bridge now adds `permissions.ask` rules (rm, rmdir, mv, cp, sed, find -delete/-exec, xargs); Claude Code evaluates ask before allow. Checked live on the Mac: `rm` reached the PermissionRequest hook (test hook denied it; file kept). Read-only commands (`ls`, `cat`, `git status`…) still run without asking, so Always is offered only for commands Claude Code actually asks about.
- **Approval expiry** stays at 120 s, ending in a denial (ADR 0009), now on every account.

## Consequences
- Anyone can create an account. Speech-to-text and cleanup still run on the developer's OpenAI key, so
  per-account limits matter: 60 tasks per hour per device, recordings limited per device. A daily
  per-account transcription cap is a follow-up before a public launch.
- Real email needs a Resend account and a domain the developer owns. Until then sign-in is *mock*, with
  the code in the server log.
- Phone and Mac setup no longer needs the developer's Terminal: the user signs in, then types the codes.

## Verification
- Backend: 76/76 tests (*mock*). 10 new tests cover:
  - sign-in, wrong or expired codes, limits, and that the email is not stored;
  - adding and removing a watch and Mac from the phone, and a new Mac replacing the old one;
  - two accounts never seeing each other's Mac or tasks;
  - rotation and its grace period;
  - risky prompts: 409 without `sure`, blocked mode, never always-allowed;
  - an Always rule reaching the next claim and being removable;
  - moving the old setup into an account;
  - the risk rules.
- Bridge: 24/24 (*mock*), covering allow rules (with unsafe ones dropped), a blocked prompt stopping the
  task, `pair-mac` writing a private token, and rotation.
- Hardware, 2026-12-12: **PASS** for P5-1 (sign-in and move), P5-2 (devices list), P5-3a (risky + Are you sure?, after the ask-rules fix) and P5-3b (Always). Still to try on hardware: removing a device and adding one by code, and real email (needs Resend).
