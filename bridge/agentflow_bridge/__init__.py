"""AgentFlow desktop bridge (Phase 4, docs/adr/0009-desktop-bridge.md).

Runs on the user's own Mac with the user's own Claude credentials. Claims Claude Code
tasks from the AgentFlow server and runs them with the Claude Agent SDK, only inside
folders this Mac's config allows. Permission prompts go to the user's watch."""
