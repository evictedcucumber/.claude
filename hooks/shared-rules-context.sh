#!/usr/bin/env bash
# SubagentStart hook: adds shared/<name>.md for each name given, for agents that skip CLAUDE.md.
set -euo pipefail

dir="$(dirname "$0")/../shared"
for name in "$@"; do cat "$dir/$name.md"; echo; done |
  jq -Rs '{hookSpecificOutput: {hookEventName: "SubagentStart", additionalContext: .}}'
