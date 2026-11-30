#!/usr/bin/env bash
# Checks agents and skills for drift. Prints one "path: message" line per problem; exits 1 if any.
# Report sections must match within a group: researcher*, test-reviewer, and all other agents.
# Usage: lint-config.sh [repo-root]
set -euo pipefail

root=${1:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}
cd -- "$root"

problems=0
problem() {
  printf '%s: %s\n' "$1" "$2"
  problems=1
}

frontmatter() { awk 'NR == 1 && /^---$/ { in_fm = 1; next } in_fm && /^---$/ { exit } in_fm' "$1"; }
field() { frontmatter "$1" | sed -n "s/^$2: *//p" | head -n 1; }
hooks_block() { frontmatter "$1" | awk '/^hooks:/ { in_hooks = 1; next } in_hooks && /^[^ ]/ { exit } in_hooks'; }
pre_tool_use_hook() { hooks_block "$1" | awk '/^  [A-Za-z]+:/ { keep = /^  PreToolUse:/ } keep'; }
report() { sed -n '/^## Report$/,$p' "$1"; }
report_turns() { report "$1" | sed -n 's/.*You have at most \([0-9]*\) turns.*/\1/p' | head -n 1; }
report_normalised() { report "$1" | sed 's/You have at most [0-9]* turns/You have at most N turns/'; }

hook_block() {
  cat <<HOOK
  PreToolUse:
    - matcher: "Bash|Monitor"
      hooks:
        - type: command
          command: '"\$HOME/.claude/hooks/readonly-bash.sh"$1 || exit 2'
HOOK
}
allowed_hooks=("$(hook_block '')" "$(hook_block ' --allow-tests')")

shopt -s nullglob
agents=(agents/*.md)
reference_disallowed=
declare -A reference_report reference_file

for file in "${agents[@]}"; do
  name=$(basename "$file" .md)

  [[ $(field "$file" name) == "$name" ]] || problem "$file" "name does not match file name '$name'"

  max_turns=$(field "$file" maxTurns)
  turns=$(report_turns "$file")
  [[ -n $turns && $turns == "$max_turns" ]] ||
    problem "$file" "maxTurns '$max_turns' does not match Report turns '$turns'"

  group=default
  [[ $name == researcher* ]] && group=researcher
  [[ $name == test-reviewer ]] && group=$name
  if [[ -z $(report "$file") ]]; then
    problem "$file" "missing '## Report' section"
  elif [[ -z ${reference_report[$group]:-} ]]; then
    reference_report[$group]=$(report_normalised "$file")
    reference_file[$group]=$file
  elif [[ $(report_normalised "$file") != "${reference_report[$group]}" ]]; then
    problem "$file" "Report section differs from ${reference_file[$group]}"
  fi

  grep -qF "\`$name\`" output-styles/orchestrator.md ||
    problem "$file" "agent '$name' not in backticks in output-styles/orchestrator.md"

  tools=$(field "$file" tools)
  disallowed=$(field "$file" disallowedTools)
  if [[ -z $tools && -z $disallowed ]]; then
    problem "$file" "has neither tools nor disallowedTools"
  fi
  if [[ -n $disallowed ]]; then
    [[ $disallowed == *mcp__\** ]] || problem "$file" "disallowedTools lacks mcp__*"
    if [[ -z $reference_disallowed ]]; then
      reference_disallowed=$disallowed
      disallowed_file=$file
    elif [[ $disallowed != "$reference_disallowed" ]]; then
      problem "$file" "disallowedTools differs from $disallowed_file"
    fi
  fi

  if [[ ", $tools," == *", Bash,"* ]]; then
    hooks=$(pre_tool_use_hook "$file")
    [[ $hooks == "${allowed_hooks[0]}" || $hooks == "${allowed_hooks[1]}" ]] ||
      problem "$file" "Bash agent lacks the exact readonly-bash.sh PreToolUse hook (matcher \"Bash|Monitor\", command ending '|| exit 2')"
  fi
done

for file in skills/*/SKILL.md; do
  dir=$(basename "$(dirname "$file")")
  [[ $(field "$file" name) == "$dir" ]] || problem "$file" "name does not match directory '$dir'"
done

exit "$problems"
