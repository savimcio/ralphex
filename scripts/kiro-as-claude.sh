#!/usr/bin/env bash
# kiro-as-claude.sh - wraps kiro CLI to produce Claude-compatible stream-json output.
#
# this script converts kiro-cli plain text output into the Claude stream-json format
# that ralphex's ClaudeExecutor can parse, allowing kiro to be used as a drop-in
# replacement for claude in task and review phases.
#
# config example (~/.config/ralphex/config or .ralphex/config):
#   claude_command = /path/to/kiro-as-claude.sh
#   claude_args =
#
# environment variables:
#   KIRO_MODEL          - kiro model to use (default: kiro default)
#   KIRO_TRUST_TOOLS    - set to 1 to add --trust-tools flag (default: unset)
#   KIRO_VERBOSE        - set to 1 to print debug info to stderr (default: 0)

set -euo pipefail

# verify jq is available (required for JSON construction)
command -v jq >/dev/null 2>&1 || { echo "error: jq is required but not found" >&2; exit 1; }

# extract prompt from -p argument (last two args from ClaudeExecutor).
# all other flags are ignored gracefully (--dangerously-skip-permissions, etc.)
prompt=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        -p) prompt="${2:-}"; shift; shift 2>/dev/null || true ;;
        *)  shift ;; # ignore unknown flags
    esac
done

if [[ -z "$prompt" ]]; then
    echo "error: no prompt provided (-p flag required)" >&2
    exit 1
fi

# configurable via environment
KIRO_MODEL="${KIRO_MODEL:-}"
KIRO_TRUST_TOOLS="${KIRO_TRUST_TOOLS:-}"
KIRO_VERBOSE="${KIRO_VERBOSE:-0}"

if [[ "$KIRO_VERBOSE" == "1" ]]; then
    echo "kiro-as-claude: prompt length=${#prompt}" >&2
fi

# build kiro-cli arguments
kiro_args=(chat --no-interactive)
[[ -n "$KIRO_MODEL" ]] && kiro_args+=(--model "$KIRO_MODEL")
[[ -n "$KIRO_TRUST_TOOLS" && "$KIRO_TRUST_TOOLS" != "0" ]] && kiro_args+=(--trust-tools)
kiro_args+=(-p "$prompt")

if [[ "$KIRO_VERBOSE" == "1" ]]; then
    echo "kiro-as-claude: running kiro-cli ${kiro_args[*]}" >&2
fi

# run kiro-cli and convert plain text output to claude stream-json format.
# each line of output becomes a content_block_delta event.
# signals (<<<RALPHEX:ALL_TASKS_DONE>>>, <<<RALPHEX:TASK_FAILED>>>) pass through in the text
# and are detected automatically by ralphex's ClaudeExecutor.
#
# capture exit code via a temp file since pipefail + || true lose PIPESTATUS.
# stderr is captured to a file and emitted after the main stream, enabling
# ralphex error/limit pattern detection on rate-limit/auth errors.
exit_file=$(mktemp)
stderr_file=$(mktemp)
trap 'rm -f "$exit_file" "$stderr_file"' EXIT

(kiro-cli "${kiro_args[@]}" 2>"$stderr_file"; echo $? > "$exit_file") | while IFS= read -r line || [[ -n "$line" ]]; do
    jq -cn --arg text "$line" \
        '{type: "content_block_delta", delta: {type: "text_delta", text: ($text + "\n")}}' || true
done || true

# emit stderr as content_block_delta events for error/limit pattern detection
if [[ -s "$stderr_file" ]]; then
    while IFS= read -r err_line || [[ -n "$err_line" ]]; do
        [[ -z "$err_line" ]] && continue
        jq -cn --arg text "$err_line" \
            '{type: "content_block_delta", delta: {type: "text_delta", text: ($text + "\n")}}' || true
    done < "$stderr_file"
fi

exit_code=$(cat "$exit_file" 2>/dev/null || echo "1")
exit_code="${exit_code:-1}"

if [[ "$exit_code" -ne 0 ]]; then
    # emit failure signal on non-zero exit
    jq -cn --arg text "kiro-cli exited with code $exit_code" \
        '{type: "content_block_delta", delta: {type: "text_delta", text: ($text + "\n<<<RALPHEX:TASK_FAILED>>>\n")}}'
fi

# emit result event to signal end of execution
echo '{"type":"result","result":""}'
