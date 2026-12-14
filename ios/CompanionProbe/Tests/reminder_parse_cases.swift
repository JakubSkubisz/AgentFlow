// Voice reminders (ADR 0026): phrase → (title, due). Run with scripts/test-reminder-parse.sh.
var cal = Calendar(identifier: .gregorian)
cal.timeZone = TimeZone(identifier: "America/Chicago")!
let us = Locale(identifier: "en_US")
func at(_ s: String) -> Date {
    let f = DateFormatter(); f.calendar = cal; f.timeZone = cal.timeZone; f.locale = us
    f.dateFormat = "yyyy-MM-dd HH:mm:ss"
    return f.date(from: s)!
}
func show(_ d: Date?) -> String {
    guard let d else { return "none" }
    let f = DateFormatter(); f.calendar = cal; f.timeZone = cal.timeZone; f.locale = us
    f.dateFormat = "yyyy-MM-dd HH:mm"
    return f.string(from: d)
}
let sunAfternoon = at("2026-12-13 14:10:37")   // a Sunday
let sunEvening = at("2026-12-13 20:46:05")
let monMorning = at("2026-12-14 08:00:00")

// (now, said, title or nil = not a reminder, due)
let cases: [(Date, String, String?, String)] = [
  (sunAfternoon, "Remind me to call Sam at 5", "Call Sam", "2026-12-13 17:00"),
  (sunAfternoon, "Remind me to call Sam at 5pm.", "Call Sam", "2026-12-13 17:00"),
  (sunAfternoon, "remind me tomorrow at 9 to email Dana", "Email Dana", "2026-12-14 09:00"),
  (sunAfternoon, "Remind me in 20 minutes to check the oven", "Check the oven", "2026-12-13 14:30"),
  (sunAfternoon, "Remind me to buy milk", "Buy milk", "none"),
  (sunAfternoon, "Remind me on Friday to pay rent", "Pay rent", "2026-12-18 09:00"),
  (sunAfternoon, "remind me tonight to stretch", "Stretch", "2026-12-13 20:00"),
  (sunAfternoon, "Remind me at 7:30 to take my pills", "Take my pills", "2026-12-13 19:30"),
  (sunAfternoon, "Remind me to call mom at 10 in the morning", "Call mom", "2026-12-14 10:00"),
  (sunAfternoon, "Remind me next Monday at noon to book the dentist", "Book the dentist", "2026-12-14 12:00"),
  (sunAfternoon, "Remind me in an hour to move the car", "Move the car", "2026-12-13 15:10"),
  (sunAfternoon, "Remind me at 8 to run", "Run", "2026-12-13 20:00"),
  (sunAfternoon, "Set a reminder for 6 pm to cook dinner", "Cook dinner", "2026-12-13 18:00"),
  (sunAfternoon, "Remind me at five thirty to leave", "Leave", "2026-12-13 17:30"),
  (sunAfternoon, "Reminder, dentist on Tuesday at 2", "Dentist", "2026-12-15 14:00"),
  (sunAfternoon, "Remind me to call Sam at 5 tomorrow morning", "Call Sam", "2026-12-14 05:00"),
  (sunAfternoon, "Remind me at 17:30 to stretch", "Stretch", "2026-12-13 17:30"),
  (sunAfternoon, "Remind me at 9 tonight to take the bins out", "Take the bins out", "2026-12-13 21:00"),
  (sunAfternoon, "Remind me this evening to call dad", "Call dad", "2026-12-13 19:00"),
  (sunAfternoon, "Remind me in half an hour to check the laundry", "Check the laundry", "2026-12-13 14:40"),
  (sunAfternoon, "Remind me to stretch in 45 minutes.", "Stretch", "2026-12-13 14:55"),
  (sunAfternoon, "Remind me on December 21 to renew the passport", "Renew the passport", "2026-12-21 09:00"),
  (sunAfternoon, "Remind me to call Sam at 5 on Friday", "Call Sam", "2026-12-18 17:00"),
  (sunAfternoon, "Can you remind me to water the plants at 6", "Water the plants", "2026-12-13 18:00"),
  (sunAfternoon, "Hey, remind me about the meeting tomorrow at 10:15 am", "The meeting", "2026-12-14 10:15"),
  (sunAfternoon, "Remind me to buy oat milk at the store", "Buy oat milk at the store", "none"),
  (sunAfternoon, "Remind me to call Sam at 5 o'clock", "Call Sam", "2026-12-13 17:00"),
  (sunAfternoon, "Remind me at 10", "Reminder", "2026-12-13 22:00"),
  (sunAfternoon, "Remind me in 2 hours to call back", "Call back", "2026-12-13 16:10"),
  (sunAfternoon, "Remind me Saturday morning to buy flowers", "Buy flowers", "2026-12-19 09:00"),
  (sunAfternoon, "Remind me at 12 to eat lunch", "Eat lunch", "2026-12-14 12:00"),
  (sunAfternoon, "Remind me at midnight to sleep", "Sleep", "2026-12-14 00:00"),
  (sunEvening, "Remind me at 8 to run", "Run", "2026-12-14 08:00"),
  (sunEvening, "remind me tonight to stretch", "Stretch", "2026-12-13 21:00"),
  (sunEvening, "Remind me in 20 minutes to check the oven", "Check the oven", "2026-12-13 21:06"),
  (sunEvening, "Remind me at 5 to call Sam", "Call Sam", "2026-12-14 17:00"),
  (monMorning, "Remind me on Monday to call Sam", "Call Sam", "2026-12-14 09:00"),
  (monMorning, "Remind me at 7 to stretch", "Stretch", "2026-12-14 19:00"),
  (monMorning, "Remind me Monday at 7 am to stretch", "Stretch", "2026-12-21 07:00"),
  // not reminders
  (sunAfternoon, "Remember to buy milk", nil, ""),
  (sunAfternoon, "I need to remind Sam about the party", nil, ""),
  (sunAfternoon, "Reminders are useful", nil, ""),
  (sunAfternoon, "Reminder", nil, ""),
  (sunAfternoon, "Notion, remind me to call Sam", nil, ""),
]
var fails = 0
for (now, said, title, due) in cases {
  let r = ReminderParse.parse(said, now: now, calendar: cal)
  let ok = title == nil ? r == nil : (r?.title == title && show(r?.due) == due)
  if !ok { fails += 1; print("FAIL:", said, "->", r.map { "\($0.title) | \(show($0.due))" } ?? "nil", "  wanted:", title ?? "nil", due) }
}
// What the watch shows.
let shown: [(Date?, String)] = [
  (nil, "no time"),
  (at("2026-12-13 17:00:00"), "today 5:00 PM"),
  (at("2026-12-14 09:00:00"), "tomorrow 9:00 AM"),
  (at("2026-12-18 09:00:00"), "Fri 9:00 AM"),
  (at("2026-12-21 09:00:00"), "Mon, Dec 21, 9:00 AM"),
]
for (d, want) in shown {
  let got = ReminderParse.describe(d, now: sunAfternoon, calendar: cal, locale: us)
  if got != want { fails += 1; print("FAIL describe:", got, "wanted:", want) }
}
// The answer after it's set: the time always on its own line.
let answers: [(Date?, String)] = [
  (nil, "Added to Reminders\nno time"),
  (at("2026-12-13 17:00:00"), "Set for today\n5:00 PM"),
  (at("2026-12-14 10:00:00"), "Set for tomorrow\n10:00 AM"),
  (at("2026-12-18 09:00:00"), "Set for Fri\n9:00 AM"),
  (at("2026-12-21 09:00:00"), "Set for Dec 21\n9:00 AM"),
]
for (d, want) in answers {
  let got = ReminderParse.answer(d, now: sunAfternoon, calendar: cal, locale: us)
  if got != want { fails += 1; print("FAIL answer:", got.debugDescription, "wanted:", want.debugDescription) }
}
let total = cases.count + shown.count + answers.count
print("\(total - fails)/\(total) passed")
