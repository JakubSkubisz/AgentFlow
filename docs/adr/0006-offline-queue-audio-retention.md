# ADR 0006 — Offline queue: keep a clip on the phone until it uploads

- Status: accepted (approved by the user on 2026-12-12). Built and verified on hardware (TECHNICAL_VALIDATION OQ-1).
- Context:
  - CLAUDE.md says raw audio is deleted after transcription.
  - A capture made without signal can't be transcribed yet. Deleting it would lose what the user said.

## Decision
The iPhone app keeps a clip **until it has been transcribed**, and deletes it at once after that (`ios/CompanionProbe/CompanionProbe/UploadQueue.swift`).

- **Where the clip lives:** the app's private Application Support folder.
  - Excluded from iCloud backups.
  - File protection `completeUntilFirstUserAuthentication`.
- **Retries are bounded:**
  - At most 10 automatic attempts.
  - Gaps grow from 30 s to 30 min.
  - An immediate try whenever the network comes back or the app is opened.
  - Only network and server errors (5xx, 429, 408) are retried. Pairing, size and format errors fail at once, because they need the user.
- **After 10 failed attempts:** the thought is marked failed and keeps its clip, so the user can tap **Retry**.
- **Hard limit:** any clip still on the phone after **7 days** is deleted. The thought stays, marked "not sent".
- **No duplicates:** each capture uploads with its own idempotency key. A retry can't create a second recording on the server, and one that already finished returns its transcript.
- **Deleting a thought** also deletes its clip.

## Consequences
- Nothing said without signal is lost. The watch shows "Saved for later", and Home shows "N waiting to send".
- Raw audio can now sit on the phone for up to 7 days, but only for captures that couldn't be sent. The server-side rule is unchanged.
