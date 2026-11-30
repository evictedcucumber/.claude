#!/usr/bin/env bash
#
# Tests for turn-budget.sh. Run: hooks/test-turn-budget.sh
#
# Builds small subagent transcripts in a temp dir, runs the hook on them, and
# checks when it adds a note. Also checks that every agent passes the hook its
# own maxTurns.

set -uo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
hook=$here/turn-budget.sh
agents=$here/../agents
fail=0
count=0

# Claude Code skips a hook it can't execute, so check the mode bit.
if [[ ! -x "$hook" ]]; then
  echo "FAIL: $hook is not executable (run: chmod +x $hook)"
  fail=1
fi

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/sess/subagents"
transcript=$tmp/sess/subagents/agent-a1.jsonl

# Transcript builders. prompt <promptId>; turn <msgId> <toolUseId>... adds one
# assistant response with those tool calls, followed by their results.
pid=p0
reset() { : >"$transcript"; }
prompt() {
  pid=$1
  jq -cn --arg p "$pid" '{type: "user", promptId: $p, message: {role: "user", content: "go"}}' >>"$transcript"
}
turn() {
  local mid=$1 id
  shift
  # Claude Code writes one entry per content block, all with the same message id.
  for id in "$@"; do
    jq -cn --arg m "$mid" --arg i "$id" \
      '{type: "assistant", message: {id: $m, content: [{type: "tool_use", id: $i}]}}' >>"$transcript"
  done
  for id in "$@"; do
    jq -cn --arg p "$pid" --arg i "$id" \
      '{type: "user", promptId: $p, message: {role: "user", content: [{type: "tool_result", tool_use_id: $i}]}}' >>"$transcript"
  done
}
turns() { # turns <first> <last>: one single-call turn each, ids m<n>/t<n>
  local n
  for ((n = $1; n <= $2; n++)); do turn "m$n" "t$n"; done
}

# check <name> <expect: none|warn|final> <max> <tool_use_id> [agent_id] [event]
check() {
  local name=$1 expect=$2 max=$3 id=$4 agent=${5-a1} event=${6:-PostToolUse} out rc got ctx
  count=$((count + 1))
  out=$(jq -n --arg a "$agent" --arg t "$tmp/sess.jsonl" --arg i "$id" --arg e "$event" \
    '{agent_id: $a, transcript_path: $t, tool_use_id: $i, hook_event_name: $e}
     | if $a == "" then del(.agent_id) else . end' | "$hook" "$max")
  rc=$?
  if [[ -z "$out" ]]; then
    got=none
  elif [[ $(jq -r '.hookSpecificOutput.hookEventName' <<<"$out") != "$event" ]]; then
    got=bad-event
  else
    ctx=$(jq -r '.hookSpecificOutput.additionalContext' <<<"$out")
    if [[ "$ctx" == *"next response should be the final report"* ]]; then got=final; else got=warn; fi
  fi
  if [[ $rc -ne 0 || "$got" != "$expect" ]]; then
    echo "FAIL: $name: expected $expect (exit 0), got $got (exit $rc)"
    fail=1
  fi
}

# max 20: note at turn 15 (75%), then at 17, 18 (warn) and 19, 20 (final).
reset; prompt p1; turns 1 14
check "below 75%" none 20 t14
turns 15 15
check "at 75%" warn 20 t15
turns 16 16
check "between 75% and the last turns" none 20 t16
turns 17 18
check "3 left" warn 20 t17
check "2 left" final 20 t18
turns 19 20
check "1 left" final 20 t19
check "at the limit" final 20 t20

# Parallel calls in one response are one turn, noted once.
reset; prompt p1; turns 1 14; turn m15 t15a t15b t15c
check "parallel: first call" warn 20 t15a
check "parallel: later call" none 20 t15b
check "parallel: calls count once" none 20 t15c

# The count starts over at the latest prompt (a SendMessage resume).
reset; prompt p1; turns 1 20; prompt p2; turns 21 22
check "resume resets the count" none 20 t22
turns 23 35
check "resumed run reaches 75%" warn 20 t35

# A tool call whose response isn't in the transcript yet is the next turn.
reset; prompt p1; turns 1 14
check "call not yet written" warn 20 t-unwritten

# Edge cases: all exit 0, and most stay silent.
reset; prompt p1; turns 1 15
check "agent_id with agent- prefix" warn 20 t15 agent-a1
check "PostToolUseFailure event" warn 20 t15 a1 PostToolUseFailure
check "not a subagent" none 20 t15 ""
check "unknown agent" none 20 t15 a2
check "missing limit" none "" t15
check "bad limit" none abc t15
printf '{not json\n' >>"$transcript"
check "corrupt transcript" none 20 t15

# Every agent runs the hook on both events with its own maxTurns.
for f in "$agents"/*.md; do
  count=$((count + 1))
  max=$(sed -n 's/^maxTurns: *\([0-9]*\)$/\1/p' "$f")
  args=$(grep -o 'turn-budget\.sh" [0-9]*' "$f" | sed 's/.* //' | sort -u)
  events=$(grep -cE '^  PostToolUse(Failure)?:$' "$f")
  if [[ -z "$max" || "$args" != "$max" || "$events" != 2 ]]; then
    echo "FAIL: $(basename "$f"): maxTurns '$max', turn-budget.sh args '${args//$'\n'/ }', $events of 2 hook events"
    fail=1
  fi
done

if ((fail)); then
  echo "turn-budget tests FAILED"
  exit 1
fi
echo "all $count turn-budget cases passed"
