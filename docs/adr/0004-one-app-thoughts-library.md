# ADR 0004 — One iPhone app for every watch, which also stores your thoughts

- Status: accepted (the user chose the direction on 2026-12-11). Nothing is built or verified yet.
- Context:
  - ADR 0003 chooses the microphone by device.
  - As first written, watches with a mic would bypass the iPhone app.
  - The user wants every watch to connect to the same AgentFlow iPhone app. The app should keep every capture, like Pebble's app does for the Index 01 ring.

## Decision
**1. The iPhone app is the hub for all watches.**

| Device | Capture | Path into the app |
|---|---|---|
| No mic (e.g. FR265) | iPhone mic, in armed mode (ADR 0003) | The watch sends `start`/`stop`; the app records |
| Has `Audio.Capture` | Watch mic | Audio chunks over `Communications.transmit` to the app |

- **Phone out of reach (watch-mic devices only):** the watch keeps a bounded buffer and syncs when the link returns, as Pebble's ring does.
- **Fallback:** `makeWebRequest` through Garmin Connect to the backend. The app then pulls that capture from the backend, so it still shows up in the library.

**2. The app keeps a "Thoughts" library.**
- **Every capture is saved, whether or not it is sent anywhere.** Each entry holds:
  - time and source (watch mic or iPhone mic);
  - the original transcript, and the cleaned text kept separately (CLAUDE.md);
  - where it went: kept as a note, Claude or Claude Code;
  - task status and result.
- **Works offline:** captures are queued and transcribed when the phone is back online. Retries are automatic and bounded, and the app shows "N waiting".
- **Find and use them:** search, filter by destination or status, pin, delete, and share/export as text or Markdown. Exposing them to Claude through an MCP server comes later (ROADMAP idea #16).

**3. Two actions on the watch.**
- **Default:** a capture is saved as a thought.
- **Ask:** sending to Claude or Claude Code is a choice on Review, or via the mode switch (ROADMAP idea #2). This matches Pebble's "click-hold = note" and "double-click-hold = ask".

**4. Where things are stored.**
- Thoughts live on the phone and sync to the Mac backend, which already stores transcripts.
- Raw audio follows the existing rule: it is deleted after transcription. Keeping it longer is still an open decision (ROADMAP idea #19).

## Consequences
- The iPhone app grows from a recorder into the main app: library, queue, sync and settings. This is the largest new piece of work.
- One pairing and one place to see everything, whichever watch is used.
- Watch-mic devices now depend on the companion app being reachable over Bluetooth. Watch-side buffering and the Garmin Connect fallback cover the gaps.
- The new transport (`transmit` of audio chunks) must be measured on hardware before it is relied on. Measure throughput, memory, link drops, and the iOS SDK bug where `sendMessage` stalls after a link drop (CIQQA-4834, reported for the phone→watch direction).

## Sources
- [Garmin forum: no set limit on message size beyond device memory](https://forums.garmin.com/developer/connect-iq/f/discussion/2524/ble-data-transmission) — not official
- [iOS Mobile SDK 1.8.0 bug CIQQA-4834](https://forums.garmin.com/developer/connect-iq/i/bug-reports/ios-mobile-sdk-1-8-0-sendmessage-completion-never-called-after-a-link-drop-during-a-transfer-later-sends-stuck-until-app-restart)
- [Pebble Index 01 getting started (sync and storage behaviour)](https://help.repebble.com/en/articles/15434751-index-01-getting-started-guide)
