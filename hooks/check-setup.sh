#!/usr/bin/env bash
# SessionStart check: warns when the hook setup is broken. Prints nothing if fine.
# Needs bash only; always exits 0.

problems=()

# readonly-bash.sh needs bash 4.4+, jq, and GNU timeout
if ((BASH_VERSINFO[0] < 4 || (BASH_VERSINFO[0] == 4 && BASH_VERSINFO[1] < 4))); then
  problems+=("bash ${BASH_VERSION} is older than 4.4")
fi
for tool in jq timeout; do
  command -v "$tool" >/dev/null || problems+=("$tool is not on PATH")
done

here=.
[[ ${BASH_SOURCE[0]} == */* ]] && here=${BASH_SOURCE[0]%/*}
for script in "$here"/*.sh; do
  [[ -x $script ]] || problems+=("$script is not executable")
done

((${#problems[@]})) || exit 0

# Build JSON without jq: escape backslashes, then quotes
list=""
for p in "${problems[@]}"; do
  p=${p//\\/\\\\}
  list+="${p//\"/\\\"}; "
done
msg="Hook setup is broken: ${list}read-only agents will have their Bash commands blocked until this is fixed."
printf '{"systemMessage":"%s","hookSpecificOutput":{"hookEventName":"SessionStart","additionalContext":"%s"}}\n' "$msg" "$msg"
exit 0
