#!/usr/bin/env bash
# SubagentStart hook: adds shared/<name>.md for each name given, for agents that skip CLAUDE.md.
set -euo pipefail

dir="$(dirname "$0")/../shared"
for name in "$@"; do
  if [[ ! -f $dir/$name.md ]]; then
    echo "error: missing shared rules file: shared/$name.md" >&2
    exit 1
  fi
  cat "$dir/$name.md"
  echo
done | jq -Rs '{hookSpecificOutput: {hookEventName: "SubagentStart", additionalContext: .}}'
