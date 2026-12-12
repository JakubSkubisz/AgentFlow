# ADR 0015: Short-recording check (hold-to-talk dropped)

- Status: accepted 2026-12-12. The user asked for roadmap ideas #1 and #4, then dropped #1.

## Decision
**Short-recording check (roadmap #4)**
- A transcript with **fewer than 3 words** (often a stray press) shows "You said · short" in amber on
  Review.
- Choosing an agent for it (Claude, Claude Code, Type on Mac) opens an extra screen: "Only N words",
  the words, "Send to Claude Code?" with Send / Back. Nothing goes to an agent without that Send.
- Save is unchanged: short captures are already kept in Thoughts and can be deleted there.

**Hold-to-talk (roadmap #1): dropped.**
- It was built and then removed the same day, before any hardware test.
- The user's reason: "it may be awkward to hold it" on a watch.
- Recording stays press START to start and press START (or tap) to stop.
- It was then re-added at the user's request and tried once on the FR265 (*verified on hardware*,
  diagnostic build): letting go did not stop the recording. The on-screen event log read
  `P0 h0 S60 S230`, which means:
  - `onKeyPressed` (P) and `onSelect` (h) both arrived when START went down (0.0 s), so on the FR265
    START's select fires on press, not release;
  - `onKeyReleased` never reached the app (no `U`);
  - further `onSelect` events arrived at 6.0 s and 23.0 s.
- The user then dropped it again ("no need for this option at the moment"). If it returns, start from
  this finding: the release event is not delivered after the view changes on press.

## Verification
- Builds without warnings for fr265, fr265s, fr970 (*simulator not run*).
- Hardware: SG-1, see TECHNICAL_VALIDATION.md.
