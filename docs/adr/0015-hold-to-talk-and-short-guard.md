# ADR 0015: Hold-to-talk and the short-recording check

- Status: accepted. The user asked for roadmap ideas #1 and #4 ("do 1 and 2") on 2026-12-12.

## Decision
**Hold-to-talk (roadmap #1)**
- On Home, START pressed down starts the recording at once (`onKeyPressed`).
- When START is let go (`onKeyReleased`):
  - held **under 0.6 s**: a normal press. Recording continues until START is pressed again, as before
    (good for long dictation);
  - held **0.6 s or more**: hold-to-talk. Letting go stops the recording and goes to Review.
  - let go before the phone confirmed the mic (no buzz yet): the recording is cancelled with "Keep
    holding until it buzzes, then talk." Nothing was captured, so nothing is lost.
- The same press must not act twice. Select events from the starting press are ignored until START is
  let go (plus 0.4 s), on every voice screen. If a release event were ever lost, START unlocks after
  36 s.
- The 30-second limit is unchanged. Touch keeps tap-to-start and tap-to-stop.
- Screens: Home shows "Hold START to talk"; Recording shows "Let go to stop" while held.

**Short-recording check (roadmap #4)**
- A transcript with **fewer than 3 words** (often a stray press) shows "You said · short" in amber on
  Review.
- Choosing an agent for it (Claude, Claude Code, Type on Mac) opens an extra screen: "Only N words",
  the words, "Send to Claude Code?" with Send / Back. Nothing goes to an agent without that Send.
- Save is unchanged: short captures are already kept in Thoughts and can be deleted there.

## Verification
- Builds without warnings for fr265, fr265s, fr970 (*simulator not run*).
- Hardware: HT-1 (hold-to-talk) and SG-1 (short check), see TECHNICAL_VALIDATION.md.
