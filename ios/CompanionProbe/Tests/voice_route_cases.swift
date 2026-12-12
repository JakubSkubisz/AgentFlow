let cases: [(String, Thought.Destination?, String?)] = [
  ("Notion, buy oat milk and call the dentist.", .notion, "Buy oat milk and call the dentist."),
  ("notion: ideas for the trip", .notion, "Ideas for the trip"),
  ("Ask Claude Code to fix the failing login test.", .claudeCode, "Fix the failing login test."),
  ("Ask Claude what the capital of Peru is", .claude, "What the capital of Peru is"),
  ("Claude, what's a good tempo run?", .claude, "What's a good tempo run?"),
  ("Cloud code, run the tests.", .claudeCode, "Run the tests."),
  ("Hey Claude Code: list the files.", .claudeCode, "List the files."),
  ("Send this to Notion. Gift idea for Sam.", .notion, "Gift idea for Sam."),
  ("Save to Notion meeting notes from today", .notion, "Meeting notes from today"),
  ("Type on my Mac, Dear Sam, thanks for the help.", .mac, "Dear Sam, thanks for the help."),
  ("Send it to my Mac: hello world", .mac, "Hello world"),
  ("Mac, hello there", .mac, "Hello there"),
  // not commands
  ("Notion is a great app for notes", nil, nil),
  ("Claude said the tests pass", nil, nil),
  ("I need to ask Claude about this later", nil, nil),
  ("Buy oat milk", nil, nil),
  ("Notion,", nil, nil),
  ("Claude Code.", nil, nil),
  ("My Macbook battery is dying", nil, nil),
  ("Cloudy today, bring a jacket", nil, nil),
]
var fails = 0
for (input, dest, text) in cases {
  let m = VoiceRoute.parse(input)
  let ok = m?.destination == dest && (text == nil || m?.text == text)
  if !ok { fails += 1; print("FAIL:", input, "->", m.map { "\($0.destination) | \($0.text) | \($0.command)" } ?? "nil") }
}
print("\(cases.count - fails)/\(cases.count) passed")
