#!/usr/bin/env bash
#
# PostToolUse (and PostToolUseFailure) hook that tells a subagent how much of
# its turn budget is left.
#
# A subagent can't see a turn counter, so "report at about 80% of your turns"
# in a prompt doesn't work: agents run to exactly maxTurns and are stopped
# before they can deliver a report. This hook counts the agent's turns and adds
# a note to its context (additionalContext) once at 75% of the budget and then
# on every turn from 3 turns left, so it can stop and report in time.
#
# Usage in an agent's frontmatter, with the same number as its maxTurns:
#   command: '"$HOME/.claude/hooks/turn-budget.sh" 40'
#
# A turn is one assistant response, so parallel tool calls in one response
# count once and the note is added only for the first of them. The count starts
# over at the agent's latest prompt (each SendMessage resume gets a new
# promptId and a fresh budget). Hook input's transcript_path is the main
# session's transcript, so the agent's own one is found next to it at
# <session>/subagents/agent-<agent_id>.jsonl.
#
# It never blocks: on any error, or outside a subagent, it exits 0 silently.

set -uo pipefail

max=${1:-}
[[ "$max" =~ ^[1-9][0-9]*$ ]] || exit 0

input=$(cat) || exit 0
agent_id=$(jq -r '.agent_id // empty' <<<"$input" 2>/dev/null) || exit 0
main=$(jq -r '.transcript_path // empty' <<<"$input" 2>/dev/null) || exit 0
tool_use_id=$(jq -r '.tool_use_id // empty' <<<"$input" 2>/dev/null) || exit 0
event=$(jq -r '.hook_event_name // "PostToolUse"' <<<"$input" 2>/dev/null) || exit 0
[[ -n "$agent_id" && -n "$main" ]] || exit 0

transcript="${main%.jsonl}/subagents/agent-${agent_id#agent-}.jsonl"
[[ -f "$transcript" ]] || exit 0

# Prints "<turn> <first>": the current turn's number since the latest prompt,
# and whether this tool call is the first one in that turn's response.
read -r turn first < <(jq -rs --arg id "$tool_use_id" '
  def tool_ids: [(.message.content // [])[]? | objects
                 | select(.type == "tool_use") | .id];
  def is_prompt: .type == "user" and (
    (.message.content | type) == "string"
    or ([(.message.content // [])[]? | objects | .type]
        | any(. != "tool_result")));
  ([.[] | select(is_prompt)] | last | .promptId) as $pid
  | (if $pid == null then 0
     else ([to_entries[] | select(.value.promptId == $pid) | .key] | first // 0)
     end) as $start
  | [.[$start:][] | select(.type == "assistant" and (tool_ids | length) > 0)]
  | (map(.message.id) | unique | length) as $count
  | ([.[] | select(tool_ids | index($id))] | first | .message.id) as $mid
  | if $mid == null then "\($count + 1) true"
    else
      (map(select(.message.id == $mid) | tool_ids[]) | first == $id) as $first
      | (reduce .[] as $e ([]; if index([$e.message.id]) then . else . + [$e.message.id] end)
         | index($mid) + 1) as $turn
      | "\($turn) \($first)"
    end
' "$transcript" 2>/dev/null) || exit 0
[[ "$turn" =~ ^[0-9]+$ && "$first" == true ]] || exit 0

left=$((max - turn))
warn_at=$(((max * 3 + 3) / 4))
((turn == warn_at || left <= 3)) || exit 0

msg="Turn budget: this is turn $turn of this subagent's $max-turn limit ($left left). A subagent that reaches its limit is stopped before it can deliver a report."
if ((left <= 2)); then
  msg+=" So the next response should be the final report (STATUS: partial if the task is unfinished, listing what is left), with no tool calls other than the one that delivers it."
else
  msg+=" At least 2 turns are needed to write and deliver the report, so the task should be finished, or stopped with STATUS: partial and what is left, before then."
fi

jq -n --arg e "$event" --arg m "$msg" \
  '{hookSpecificOutput: {hookEventName: $e, additionalContext: $m}}'
