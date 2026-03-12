#!/usr/bin/env bash
# gemini-review_test.sh — tests gemini-review.sh with a mock gemini CLI.
#
# run from the ralphex directory:
#   bash scripts/gemini-review_test.sh

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT="$SCRIPT_DIR/gemini-review.sh"
TMPDIR_BASE=$(mktemp -d)
trap 'rm -rf "$TMPDIR_BASE"' EXIT

passed=0
failed=0
total=0

pass() {
    passed=$((passed + 1))
    total=$((total + 1))
    echo "  PASS: $1"
}

fail() {
    failed=$((failed + 1))
    total=$((total + 1))
    echo "  FAIL: $1"
    if [[ -n "${2:-}" ]]; then
        echo "        $2"
    fi
}

# create a fake gemini that echoes its arguments and stdin
stub_dir="$TMPDIR_BASE/bin"
mkdir -p "$stub_dir"
cat > "$stub_dir/gemini" << 'STUB'
#!/usr/bin/env bash
echo "ARGS:$*"
if [[ ! -t 0 ]]; then
    echo "STDIN:$(cat)"
fi
echo "review output: found 2 issues"
STUB
chmod +x "$stub_dir/gemini"

# create a test prompt file
prompt_file="$TMPDIR_BASE/prompt.txt"
echo "review this code for bugs" > "$prompt_file"

# helper to run the script with the stub gemini in PATH
run_script() {
    PATH="$stub_dir:$PATH" "$SCRIPT" "$@" 2>&1
}

echo "running gemini-review.sh tests"
echo ""

# ---------------------------------------------------------------------------
# test: no arguments
# ---------------------------------------------------------------------------
echo "test: no arguments"
output=$(run_script) || true
if echo "$output" | grep -q "prompt file path required"; then
    pass "exits with missing argument error"
else
    fail "expected missing argument error" "got: $output"
fi

# ---------------------------------------------------------------------------
# test: missing prompt file
# ---------------------------------------------------------------------------
echo "test: missing prompt file"
output=$(run_script /tmp/nonexistent-file-xyz 2>&1) || true
if echo "$output" | grep -q "prompt file not found"; then
    pass "exits with file not found error"
else
    fail "expected file not found error" "got: $output"
fi

# ---------------------------------------------------------------------------
# test: basic invocation (no env vars)
# ---------------------------------------------------------------------------
echo "test: basic invocation"
output=$(GEMINI_MODEL="" GEMINI_VERBOSE="" run_script "$prompt_file")

if echo "$output" | grep -q "review output: found 2 issues"; then
    pass "gemini output passed through"
else
    fail "expected review output" "got: $output"
fi

if echo "$output" | grep -q "\-m"; then
    fail "should not pass -m flag when model empty" "got: $output"
else
    pass "no -m flag when model empty"
fi

# ---------------------------------------------------------------------------
# test: model env var
# ---------------------------------------------------------------------------
echo "test: model env var"
output=$(GEMINI_MODEL="gemini-2.5-pro" GEMINI_VERBOSE="" run_script "$prompt_file")
args=$(echo "$output" | grep "^ARGS:" | sed 's/^ARGS://')

if echo "$args" | grep -q "\-m gemini-2.5-pro"; then
    pass "-m flag passed with model"
else
    fail "expected -m gemini-2.5-pro" "got: $args"
fi

# ---------------------------------------------------------------------------
# test: verbose mode
# ---------------------------------------------------------------------------
echo "test: verbose mode"
output=$(GEMINI_MODEL="" GEMINI_VERBOSE="1" run_script "$prompt_file" 2>&1)

if echo "$output" | grep -q "gemini-review: prompt file="; then
    pass "verbose prints prompt file"
else
    fail "expected verbose prompt file info" "got: $output"
fi

if echo "$output" | grep -q "gemini-review: prompt size="; then
    pass "verbose prints prompt size"
else
    fail "expected verbose prompt size info" "got: $output"
fi

if echo "$output" | grep -q "gemini-review: running gemini"; then
    pass "verbose prints command"
else
    fail "expected verbose command info" "got: $output"
fi

# ---------------------------------------------------------------------------
# test: prompt content piped via stdin to gemini
# ---------------------------------------------------------------------------
echo "test: prompt content piped via stdin"
output=$(GEMINI_MODEL="" GEMINI_VERBOSE="" run_script "$prompt_file")
stdin_content=$(echo "$output" | grep "^STDIN:" | sed 's/^STDIN://')

if echo "$stdin_content" | grep -q "review this code for bugs"; then
    pass "prompt content piped via stdin"
else
    fail "prompt content not found in stdin" "got: $stdin_content"
fi

# verify prompt is NOT passed as argv (stdin mode, not argv mode)
args=$(echo "$output" | grep "^ARGS:" | sed 's/^ARGS://')
if echo "$args" | grep -q "review this code for bugs"; then
    fail "prompt should not be in argv (stdin mode)" "got: $args"
else
    pass "prompt not in argv (correct stdin mode)"
fi

# ---------------------------------------------------------------------------
# test: non-zero exit code
# ---------------------------------------------------------------------------
echo "test: non-zero exit code"
# create a failing gemini stub
fail_dir="$TMPDIR_BASE/fail-bin"
mkdir -p "$fail_dir"
cat > "$fail_dir/gemini" << 'STUB'
#!/usr/bin/env bash
echo "something went wrong" >&2
exit 1
STUB
chmod +x "$fail_dir/gemini"

output=$(PATH="$fail_dir:$PATH" "$SCRIPT" "$prompt_file" 2>&1) || true
if echo "$output" | grep -q "gemini exited with non-zero status"; then
    pass "reports non-zero exit cleanly"
else
    fail "expected non-zero exit error" "got: $output"
fi

# ---------------------------------------------------------------------------
# test: bash -n syntax check
# ---------------------------------------------------------------------------
echo "test: bash -n syntax check"
if bash -n "$SCRIPT" 2>&1; then
    pass "no syntax errors"
else
    fail "syntax errors found"
fi

# ---------------------------------------------------------------------------
# summary
# ---------------------------------------------------------------------------
echo ""
echo "results: $passed passed, $failed failed, $total total"

if [[ $failed -gt 0 ]]; then
    exit 1
fi
