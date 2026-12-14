# ADR 0027: Walk away from a task; pick the Mac folder by voice

Date: 2026-12-13. Status: accepted.

## Context
A Claude Code task can take minutes. Until now the watch had to stay on the Working screen, where
BACK cancelled the task. An approval that came while the watch was elsewhere was lost: the
watch app ignored it, and after 120 s the server denied it. Claude Code always worked in the first
folder on the Mac's allowlist.

## Decision
1. **BACK leaves, it doesn't cancel.**
   - BACK on Working returns to Home. The task keeps running on the phone, the server and the Mac.
   - Home's title says "Claude Code working", and DOWN (or a swipe up) shows its Working screen
     again.
   - Stopping is START, then "Stop it?" (START stops; BACK keeps it going).
   - The approval screen is unchanged: BACK denies, and no answer denies.
2. **The phone keeps the task's state for the watch** (`Coordinator`):
   - the waiting approval, with its real expiry;
   - the running task (agent, last step, start time);
   - a result the watch hasn't shown yet (kept for an hour).

   Every time Home appears, the watch pings (`open: 1` right after AgentFlow starts). The phone
   answers with the approval first. If there's none, it sends the running task, but only on
   `open`, so BACK never loops back to Working. Otherwise it sends the unseen result. The watch
   sends `seen` when an answer is on screen.
3. **Interruptions.** Approvals and results may appear on Home or an error screen. They never
   appear over a recording or Review; the next Home ping brings them back. Messages that arrive
   before Home has shown once are ignored: Garmin hands a closed app its old messages when it
   opens.
4. **Buzz when away.**
   - When AgentFlow closes, the watch sends `away` (best effort).
   - While away, the phone holds task messages (they would arrive out of date). When something
     needs the user, it calls the Connect IQ Mobile SDK's `openAppRequest`, and Garmin shows an
     "open AgentFlow?" prompt on the watch. One press opens the app, which pings and shows the
     approval or answer.
   - The phone also posts an iPhone notification, which Garmin Connect mirrors to the watch:
     - approvals: always;
     - Claude Code finished or stopped: always, because it runs long;
     - other agents: only when the watch is away.
5. **Approvals last 300 s** (`limits.approval_ttl_s`, was 120 s), long enough to walk back. Still
   no answer means deny.
6. **Folder by voice.**
   - `GET /v0/tasks/projects` lists the Mac's folders; the first is the default.
   - The phone matches "Claude Code in <folder>, …" and "Ask Claude Code in <folder> to …"
     (`VoiceRoute.project`). Spaces, dashes and dots inside a name may be spoken or not.
   - Review shows "in <folder>" under the task. "Starting in <folder>" is the first step on
     Working.
   - An unknown folder is not guessed: the first folder shows on Review before anything runs.

## Consequences
- Only one task at a time, as before: asking again while one runs gets "Already asking".
- **To verify on hardware:**
  - whether `openAppRequest` buzzes the FR265 and how its prompt looks. First hardware try
    (2026-12-13): it returned `Failure_PromptNotDisplayed` ("received by the device but it chose
    not to display a message prompt", IQConstants.h) about 3 s after AgentFlow closed. The phone
    now asks once more 30 s later while something still waits (two tries at most);
  - whether `away` reaches the phone when the app closes. If it doesn't, the phone thinks the watch
    is still there, so there's no open prompt. The iPhone notifications for approvals and Claude
    Code results still come.
  - that mirrored notifications appear (AgentFlow notifications on in iPhone Settings and Garmin
    Connect).
- No Connect IQ background service: the watch app stays a plain watch app (no new permission).
