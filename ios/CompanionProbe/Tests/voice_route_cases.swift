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
  // ADR 0026: reminders
  ("Remind me to call Sam at 5", .reminder, "Call Sam"),
  ("Remind me to buy milk", .reminder, "Buy milk"),
  ("Notion, remind me to call Sam", .notion, "Remind me to call Sam"),
  ("Ask Claude to remind me what a tempo run is", .claude, "Remind me what a tempo run is"),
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
// ADR 0027: "Claude Code in <folder>, …"
let folders = ["sandbox", "web-app", "AgentFlow"]
let folderCases: [(String, String?, String?)] = [
  ("In sandbox, run the tests", "sandbox", "Run the tests"),
  ("in the sandbox folder to fix the build", "sandbox", "Fix the build"),
  ("In web app, add a footer", "web-app", "Add a footer"),
  ("on agent flow: update the readme", "AgentFlow", "Update the readme"),
  ("In the docs, fix typos", nil, nil),
  ("Run the tests in sandbox", nil, nil),
  ("In sandboxes, run it", nil, nil),
  ("In sandbox.", nil, nil),
]
for (input, folder, text) in folderCases {
  let p = VoiceRoute.project(in: input, names: folders)
  let ok = p?.project == folder && (text == nil || p?.text == text)
  if !ok { fails += 1; print("FAIL folder:", input, "->", p.map { "\($0.project) | \($0.text)" } ?? "nil") }
}
let spoken = VoiceRoute.parse("Ask Claude Code in sandbox to fix the tests")
let both = spoken.flatMap { VoiceRoute.project(in: $0.text, names: folders) }
if spoken?.destination != .claudeCode || both?.project != "sandbox" || both?.text != "Fix the tests" {
  fails += 1; print("FAIL: Ask Claude Code in sandbox …", spoken as Any, both as Any)
}
let total = cases.count + folderCases.count + 1
print("\(total - fails)/\(total) passed")
