# ADR 0023: Watch app cleanup and layout check

- Status: accepted 2026-12-12.

## Problems found
- **Evidence:** simulator screenshots of every screen on FR265 (416 px) and FR265S (360 px),
  using the longest realistic text.
- **Send to:** the four rows overlapped, and their subtitles were cut on both sizes.
- **Risky Claude Code prompt:** the heading ran off both edges.
- **Approval:** the command was cut to two lines. It is the part you most need to read.
- **Working screen:** the progress step was cut to one line on the FR265.
- **Layout:** titles and hints sat at five different heights.
- **Dead code:**
  - three "Preview" screens (sample task, approval, done) from Phase 1, used only by the demo
    tour;
  - comments still calling Claude Code a preview.

## Decision
- **Send to** shows one destination at a time, large, with its subtitle:
  - the previous and next names sit above and below, with position dots;
  - Up/Down move and Start chooses; tap the box to choose, or tap above or below it to move.
  - It fits any screen size and any number of destinations.
- **Shared layout in `Theme`:** `TITLE_Y` 16 %, `HINT_Y` 85 %, `BTN_H`, `SMALL_BTN_H`, plus
  `Theme.title` and `Theme.hint`.
- **Approval:**
  - one heading for every prompt, in red when risky;
  - "Risky · Expires in …" on the timer line;
  - room for three lines of command.
- **Working:** room for two lines of progress.
- **Home:** "N waiting to send" replaces the app name while it matters.
- **Error:** says "Back for home".
- **Removed:** the Preview screens (`PreviewViews.mc`) and `Theme.previewBadge`. The picker moved
  to `AskViews.mc`.
- **Demo tour:** uses the real Working, Approval and Answer screens with sample data. It still
  sends nothing, and the steps and timings are unchanged.
- **Layout check:** `scripts/watch-gallery.sh <dir> [devices]` builds `Gallery.mc`
  (`AGENTFLOW_GALLERY=1`, simulator only). It screenshots each screen, and
  `scripts/watch-gallery/sheet.swift` makes a contact sheet.

## Verification
- **Builds:** FR265, FR265S, FR570 42 mm and FR970, all clean.
- **Layout (*simulator only*):** after the change, every screen fits on FR265 and FR265S.
- **Memory (*simulator only*):** 37.5 kB in use, down from 41.2 kB.
- **Hardware:** WL-1, pending.
- No new Garmin APIs.
