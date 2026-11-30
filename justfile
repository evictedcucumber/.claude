set shell := ["bash", "-euo", "pipefail", "-c"]

schema_url := "https://raw.githubusercontent.com/SchemaStore/schemastore/af26ac7e94ec248966b90cd5bb6dee8b1ff59bce/src/schemas/json/claude-code-settings.json"

# List recipes
default:
    @just --list

# Run every CI check
check: shellcheck hook-tests builtin-agent-context shared-rules-context validate-settings lint-config

# Shellcheck the hook and script files
shellcheck:
    shellcheck hooks/*.sh scripts/*.sh

# Run the hook tests
hook-tests:
    hooks/test-readonly-bash.sh
    hooks/test-turn-budget.sh

# Check the built-in agent context hook output
builtin-agent-context:
    hooks/builtin-agent-context.sh | jq -e '.hookSpecificOutput.hookEventName == "SubagentStart"'

# Check the shared rules hook output
shared-rules-context:
    jq -r '.hooks.SubagentStart[].hooks[].command | select(contains("shared-rules-context.sh")) | split(" ")[1:][]' settings.json | xargs hooks/shared-rules-context.sh | jq -e '.hookSpecificOutput.additionalContext | length > 0'

# Validate settings.json against the pinned schema
validate-settings:
    pipx run check-jsonschema==0.38.2 --schemafile {{ schema_url }} settings.json

# Lint agent and skill config
lint-config:
    scripts/lint-config.sh
