#!/usr/bin/env bash
# gemini-review.sh - custom review script for ralphex external review phase.
#
# uses Gemini CLI to perform code review, allowing Gemini as the external
# reviewer in place of codex or other tools.
#
# config example (~/.config/ralphex/config or .ralphex/config):
#   external_review_tool = custom
#   custom_review_script = /path/to/gemini-review.sh
#
# environment variables:
#   GEMINI_MODEL   - gemini model to use (default: gemini default)
#   GEMINI_VERBOSE - set to 1 to print debug info to stderr (default: 0)

set -euo pipefail

# verify gemini is available
command -v gemini >/dev/null 2>&1 || { echo "error: gemini is required but not found" >&2; exit 1; }

# prompt file path is passed as the single argument
prompt_file="${1:-}"
if [[ -z "$prompt_file" ]]; then
    echo "error: prompt file path required as argument" >&2
    exit 1
fi

if [[ ! -f "$prompt_file" ]]; then
    echo "error: prompt file not found: $prompt_file" >&2
    exit 1
fi

# configurable via environment
GEMINI_MODEL="${GEMINI_MODEL:-}"
GEMINI_VERBOSE="${GEMINI_VERBOSE:-0}"

if [[ "$GEMINI_VERBOSE" == "1" ]]; then
    echo "gemini-review: prompt file=$prompt_file" >&2
    echo "gemini-review: prompt size=$(wc -c < "$prompt_file") bytes" >&2
fi

# build gemini arguments.
# prompt is piped via stdin to avoid ARG_MAX limits on large prompts
# (later iterations append Claude's response, growing the prompt significantly).
gemini_args=()
[[ -n "$GEMINI_MODEL" ]] && gemini_args+=(-m "$GEMINI_MODEL")

if [[ "$GEMINI_VERBOSE" == "1" ]]; then
    echo "gemini-review: running gemini with ${#gemini_args[@]} args" >&2
fi

# run gemini with prompt piped via stdin and output findings to stdout.
# gemini CLI outputs review text directly — no translation needed.
# non-zero exit is captured and reported cleanly.
if ! gemini ${gemini_args[@]+"${gemini_args[@]}"} < "$prompt_file"; then
    echo "error: gemini exited with non-zero status" >&2
    exit 1
fi
