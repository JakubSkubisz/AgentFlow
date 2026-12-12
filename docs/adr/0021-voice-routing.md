# ADR 0021: Voice routing

- Status: accepted 2026-12-12. Step 4, the last step of the integrations plan (Granola was
  dropped by the user).
- Context: choosing a destination on the watch takes Review → Ask → scroll → Start. Saying it
  is faster: "Notion, buy oat milk", "Ask Claude Code to fix the login test".

## Decision
- **The phone recognises a destination only at the very start** (`VoiceRoute.swift`, plain
  regular expressions with no AI call). The name must be followed by a pause (comma, colon,
  period, dash), or come after ask/tell/send/save/add/put/type …to. Recognised names: Claude,
  Claude Code (also "cloud code" and "clawed code"), Notion, Type on (my) Mac, my Mac, Mac.
  So "Notion is a great app" or "I need to ask Claude later" are not commands.
- **It only suggests.** Review on the watch shows "To Notion" and the text after the command:
  - Start, or the Send pill, sends it there. It goes through the short-recording check first.
  - Save keeps it as a note; Up opens the full agent list; Redo still works.
  - Nothing is sent without the person pressing Start.
- **The original is never changed** (CLAUDE.md):
  - `originalTranscript` and `cleanedText` stay as they were.
  - The command is parsed from the cleaned text if there is one, else the original.
  - The rest goes in `routedText`, with the destination in `routeRaw`.
  - `displayText` (what is sent to Claude, Notion, webhooks and sync) uses `routedText`.
  - Thought details show the spoken destination, then the full transcript below.
- Captures that waited for signal and were transcribed later had no Review, so they are not
  routed.

## Verification
- **Phrases (*mock*):** `scripts/test-voice-route.sh` passes 20/20 phrases: 12 commands and 8
  look-alikes that must not route.
- **Builds:** the iPhone app and the FR265 watch app build.
- **Hardware:** VR-1, pending.
