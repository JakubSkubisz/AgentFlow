# ADR 0026: "Remind me …" adds an iPhone reminder

Date: 2026-12-13. Status: accepted.

## Context
The user wants "Remind me to call Sam at 5" on the watch to create a reminder that later buzzes
the watch. The FR265 has no reminders API of its own. The iPhone does (EventKit), and Garmin
Connect already mirrors iPhone notifications to the watch.

## Decision
1. **Recognised on the phone.** A transcript that starts with "Remind me", "Set a reminder",
   "Reminder," and similar (optionally after "hey", "please" or "can you") is a spoken reminder
   (voice routing, ADR 0021). Other spoken destinations keep priority: "Notion, remind me …" is
   a Notion note.
2. **Time reader** (`ReminderParse.swift`). It is a small, predictable reader. The phrase tests
   are in `scripts/test-reminder-parse.sh`. Apple's NSDataDetector misses "at 5", "in 20
   minutes" and "at 10 in the morning", and returns times already past (tested 2026-12-13), so it
   is only the fallback for written dates ("December 21").
   - It covers relative times, today/tonight/tomorrow, weekdays, morning/afternoon/evening/night,
     noon/midnight, "5", "5:30", "5 pm", "17:30" and "five thirty".
   - A bare hour means the next time it comes round: 1–6 is PM; 7–11 is whichever comes first.
   - A day with no time gets 9 AM. Without a time, the reminder has no alert.
3. **Confirmed on the watch.** Review shows "Reminder", the title and the time it understood
   ("Call Sam" / "today 5:00 PM"), with Set · Save · Redo. START sets it. Up offers the other
   destinations. Save keeps it as a plain note. Nothing is created before START. The original
   transcript is never changed. The title is kept in `routedText` and the time in `reminderDue`.
4. **Added on the phone** with EventKit (iOS 17 `requestFullAccessToReminders`, `EKReminder`,
   `EKAlarm(absoluteDate:)`):
   - It goes in the default Reminders list, with "You said: …" as its notes.
   - The watch answers "Set for today / 5:00 PM", with the time on its own line so it never splits.
   - If Reminders isn't allowed, the watch says so, and the phone's thought gets "Add to
     Reminders" to try again.
   - Setup → Reminders shows the permission and asks for it.
5. **The buzz** is the iPhone's own reminder alert, mirrored by Garmin Connect like any other
   notification. AgentFlow adds no notification path of its own.
6. **Server:** the destination `reminder` is accepted for sync (`PUT /v0/thoughts/{uuid}`), and
   AI apps can filter by it (`recent_thoughts(destination="reminder")`).

## Consequences
- **Phone needs:** iPhone notifications for Reminders on, and Reminders allowed in Garmin Connect's
  notification settings, for the buzz. To be verified on hardware.
- **Time zone:** times are the phone's local time when the transcript arrives. "In 20 minutes"
  counts from then, not from when you press Set.
- **Not covered:** repeating reminders ("every Monday"), locations, and other languages. These
  become plain titles without a time, which the watch shows before anything is set.
