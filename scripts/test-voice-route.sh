#!/usr/bin/env bash
# Voice routing (ADR 0021): runs the phrase cases against VoiceRoute.swift with swiftc.
# No Xcode project needed: the matcher is plain Foundation.
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
{
  echo 'import Foundation'
  echo 'enum Thought { enum Destination: String { case note, claude, claudeCode, mac, notion, reminder } }'
  sed '1,/^import Foundation$/d' ios/CompanionProbe/CompanionProbe/VoiceRoute.swift
  sed '1,/^import Foundation$/d' ios/CompanionProbe/CompanionProbe/ReminderParse.swift
  cat ios/CompanionProbe/Tests/voice_route_cases.swift
  echo 'exit(fails == 0 ? 0 : 1)'
} > "$tmp/main.swift"
swiftc -O "$tmp/main.swift" -o "$tmp/t"
"$tmp/t"
