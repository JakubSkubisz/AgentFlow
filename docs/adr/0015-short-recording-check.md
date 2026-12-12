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

## Verification
- Builds without warnings for fr265, fr265s, fr970 (*simulator not run*).
- Hardware: SG-1, see TECHNICAL_VALIDATION.md.
