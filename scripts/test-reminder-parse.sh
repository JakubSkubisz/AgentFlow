#!/usr/bin/env bash
# Voice reminders (ADR 0026): runs the phrase cases against ReminderParse.swift with swiftc.
# No Xcode project needed: the reader is plain Foundation.
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
{
  echo 'import Foundation'
  sed '1,/^import Foundation$/d' ios/CompanionProbe/CompanionProbe/ReminderParse.swift
  cat ios/CompanionProbe/Tests/reminder_parse_cases.swift
  echo 'exit(fails == 0 ? 0 : 1)'
} > "$tmp/main.swift"
swiftc -O "$tmp/main.swift" -o "$tmp/t"
"$tmp/t"
