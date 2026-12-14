# ADR 0024: Approvals show the real command; old tasks never run late

Date: 2026-12-13. Status: accepted. Follows the whole-system review (docs/REVIEW-2026-12-12.md, F2–F5).

## Context
- The watch showed Claude's own one-line description of a command ("Run the tests"), not the
  command itself. Text in a repository could make a harmful command look harmless.
- Risk was judged on the command cut to 300 characters, and the patterns missed common forms.
- A task queued while the Mac slept could be claimed and run (or typed) hours later.
- One press of DOWN, or a swipe, on Review deleted the capture and re-recorded.

## Decision
1. **What you approve is the command.** The Mac sends `Run: <command>` (whitespace folded). Commands
   over 120 characters keep their start and their end with " … " between (`bridge/fmt.py`). The full
   command, up to 2000 characters, is the approval's detail on the phone. Edits show `Edit <path>`.
2. **Long = risky.** The server judges the full command. A command over 56 characters
   (`risk.WATCH_CHARS`), about what the first watch screen fits, is risky. So it always gets the
   "Are you sure?" screen, which shows its **end** ("That's how it ends"). Together the two
   screens show a command of up to about 120 characters in full. "Always" is never offered for
   risky commands, for `rm/mv/cp/sed/find/xargs`, or for anything with quotes or backslashes.
3. **Wider patterns:** `git … push`, `gh repo delete`, terraform/kubectl/helm, docker push/login,
   publishing, uploads with curl, `nc`, keychain and secret files, `osascript`, `defaults write`,
   LaunchAgents, `tccutil`, `sh -c`, and inline code with dangerous words.
4. **Old tasks fail, never run late.** A Mac task still unclaimed after 90 s
   (`limits.unclaimed_task_s`) fails with "Your Mac didn't pick it up in time. Nothing ran." The
   Mac's claim skips older tasks, and the phone's next status check marks them failed.
5. **Watch buttons:** Redo on Review and Always on approvals are only the DOWN button or a tap,
   never a swipe. Redo is one press. The phone keeps the capture it replaces until the new one is
   saved. So a Redo by mistake loses nothing: Back, no signal, nothing said or a failed upload all
   keep it. An approval ignores presses in its first second, so a press already on its way can't
   approve it.

## Consequences
- Longer everyday commands now take one more press ("Yes, run") and can't be set to Always.
  Accepted: this is the safety the product promises.
- For commands over about 120 characters, the watch shows the start and the end but not the
  middle. The phone shows all of it.
- Hardware re-test 2026-12-13: PASS (TECHNICAL_VALIDATION RT-1 to RT-4).
- Redo was first two presses ("Sure?", then DOWN again within 3 s). On hardware the user found the
  second press unwanted, and holding DOWN opens Garmin's music controls. So it became one press,
  with the safety net on the phone instead (the review's own suggestion). Checked on hardware the
  same evening: PASS (RT-3).
