#!/usr/bin/env bash
# test-kiro-wrapper.sh - integration tests for kiro-as-claude.sh wrapper.
#
# creates a mock kiro-cli and validates the wrapper produces correct
# stream-json output, handles signals, and deals with error cases.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
WRAPPER="$SCRIPT_DIR/kiro-as-claude.sh"
TMPDIR_BASE="$(mktemp -d)"
trap 'rm -rf "$TMPDIR_BASE"' EXIT

passed=0
failed=0

# helper: run a test case
run_test() {
    local name="$1"
    shift
    if "$@"; then
        echo "PASS: $name"
        passed=$((passed + 1))
    else
        echo "FAIL: $name"
        failed=$((failed + 1))
    fi
}

# helper: create a mock kiro-cli that outputs given text
create_mock() {
    local mock_path="$TMPDIR_BASE/kiro-cli"
    local exit_code="${2:-0}"
    cat > "$mock_path" <<MOCK_EOF
#!/usr/bin/env bash
cat <<'OUTPUT_EOF'
$1
OUTPUT_EOF
exit $exit_code
MOCK_EOF
    chmod +x "$mock_path"
    echo "$mock_path"
}

# helper: create a mock that writes received args to a file
create_args_mock() {
    local mock_path="$TMPDIR_BASE/kiro-cli"
    local args_file="$TMPDIR_BASE/captured_args"
    cat > "$mock_path" << MOCK_EOF
#!/usr/bin/env bash
echo "\$@" > "$args_file"
echo "ok"
MOCK_EOF
    chmod +x "$mock_path"
    echo "$args_file"
}

# --- test: prompt extraction from -p flag ---
test_prompt_extraction() {
    local args_file
    args_file=$(create_args_mock)
    PATH="$TMPDIR_BASE:$PATH" bash "$WRAPPER" -p "hello world" >/dev/null 2>&1
    local captured
    captured=$(cat "$args_file")
    [[ "$captured" == *"-p"*"hello world"* ]]
}
run_test "prompt extraction from -p flag" test_prompt_extraction

# --- test: stream-json output format ---
test_stream_json_format() {
    create_mock "line one
line two" >/dev/null
    local output
    output=$(PATH="$TMPDIR_BASE:$PATH" bash "$WRAPPER" -p "test prompt" 2>/dev/null)
    local first_line
    first_line=$(echo "$output" | head -1)
    local event_type
    event_type=$(echo "$first_line" | jq -r '.type')
    local delta_type
    delta_type=$(echo "$first_line" | jq -r '.delta.type')
    local text
    text=$(echo "$first_line" | jq -r '.delta.text')
    [[ "$event_type" == "content_block_delta" ]] && \
    [[ "$delta_type" == "text_delta" ]] && \
    [[ "$text" == "line one" ]]
}
run_test "stream-json output format matches Claude protocol" test_stream_json_format

# --- test: result event at end ---
test_result_event() {
    create_mock "output" >/dev/null
    local output
    output=$(PATH="$TMPDIR_BASE:$PATH" bash "$WRAPPER" -p "test" 2>/dev/null)
    local last_line
    last_line=$(echo "$output" | tail -1)
    local event_type
    event_type=$(echo "$last_line" | jq -r '.type')
    [[ "$event_type" == "result" ]]
}
run_test "result event emitted at end" test_result_event

# --- test: COMPLETED signal detected and emitted ---
test_completed_signal() {
    create_mock "doing work
<<<RALPHEX:ALL_TASKS_DONE>>>" >/dev/null
    local output
    output=$(PATH="$TMPDIR_BASE:$PATH" bash "$WRAPPER" -p "test" 2>/dev/null)
    echo "$output" | grep -qF "<<<RALPHEX:ALL_TASKS_DONE>>>"
}
run_test "COMPLETED signal detected and emitted" test_completed_signal

# --- test: FAILED signal detected and emitted ---
test_failed_signal() {
    create_mock "error occurred
<<<RALPHEX:TASK_FAILED>>>" >/dev/null
    local output
    output=$(PATH="$TMPDIR_BASE:$PATH" bash "$WRAPPER" -p "test" 2>/dev/null)
    echo "$output" | grep -qF "<<<RALPHEX:TASK_FAILED>>>"
}
run_test "FAILED signal detected and emitted" test_failed_signal

# --- test: unknown flags are ignored gracefully ---
test_unknown_flags() {
    create_mock "ok" >/dev/null
    local output
    output=$(PATH="$TMPDIR_BASE:$PATH" bash "$WRAPPER" \
        --dangerously-skip-permissions --output-format stream-json --verbose \
        -p "test" 2>/dev/null)
    local text
    text=$(echo "$output" | head -1 | jq -r '.delta.text')
    [[ "$text" == "ok" ]]
}
run_test "unknown flags are ignored gracefully" test_unknown_flags

# --- test: non-zero exit code produces failure signal ---
test_nonzero_exit() {
    create_mock "partial output" 1 >/dev/null
    local output
    output=$(PATH="$TMPDIR_BASE:$PATH" bash "$WRAPPER" -p "test" 2>/dev/null) || true
    echo "$output" | grep -qF "<<<RALPHEX:TASK_FAILED>>>"
}
run_test "non-zero exit code produces failure signal" test_nonzero_exit

# --- test: missing -p flag exits with error ---
test_missing_prompt() {
    create_mock "ok" >/dev/null
    ! PATH="$TMPDIR_BASE:$PATH" bash "$WRAPPER" 2>/dev/null
}
run_test "missing -p flag exits with error" test_missing_prompt

# --- test: KIRO_MODEL env var is passed ---
test_model_env() {
    local args_file
    args_file=$(create_args_mock)
    KIRO_MODEL="test-model" PATH="$TMPDIR_BASE:$PATH" bash "$WRAPPER" -p "test" >/dev/null 2>&1
    local captured
    captured=$(cat "$args_file")
    [[ "$captured" == *"--model test-model"* ]]
}
run_test "KIRO_MODEL env var is passed" test_model_env

# --- test: KIRO_TRUST_TOOLS env var adds flag ---
test_trust_tools_env() {
    local args_file
    args_file=$(create_args_mock)
    KIRO_TRUST_TOOLS=1 PATH="$TMPDIR_BASE:$PATH" bash "$WRAPPER" -p "test" >/dev/null 2>&1
    local captured
    captured=$(cat "$args_file")
    [[ "$captured" == *"--trust-tools"* ]]
}
run_test "KIRO_TRUST_TOOLS env var adds --trust-tools flag" test_trust_tools_env

# --- test: all output lines are valid JSON ---
test_all_valid_json() {
    create_mock "line1
line2
line3" >/dev/null
    local output
    output=$(PATH="$TMPDIR_BASE:$PATH" bash "$WRAPPER" -p "test" 2>/dev/null)
    local invalid=0
    while IFS= read -r line; do
        echo "$line" | jq . >/dev/null 2>&1 || { invalid=$((invalid + 1)); true; }
    done <<< "$output"
    [[ "$invalid" -eq 0 ]]
}
run_test "all output lines are valid JSON" test_all_valid_json

# --- gemini wrapper tests ---

GEMINI_WRAPPER="$SCRIPT_DIR/gemini-review.sh"

# helper: create a mock gemini that outputs given text
create_gemini_mock() {
    local mock_path="$TMPDIR_BASE/gemini"
    local exit_code="${2:-0}"
    cat > "$mock_path" <<MOCK_EOF
#!/usr/bin/env bash
cat <<'OUTPUT_EOF'
$1
OUTPUT_EOF
exit $exit_code
MOCK_EOF
    chmod +x "$mock_path"
    echo "$mock_path"
}

# --- test: gemini wrapper reads prompt file and outputs to stdout ---
test_gemini_reads_prompt() {
    create_gemini_mock "found 2 issues" >/dev/null
    local prompt_file="$TMPDIR_BASE/prompt.txt"
    echo "review this code" > "$prompt_file"
    local output
    output=$(PATH="$TMPDIR_BASE:$PATH" bash "$GEMINI_WRAPPER" "$prompt_file" 2>/dev/null)
    [[ "$output" == *"found 2 issues"* ]]
}
run_test "gemini wrapper reads prompt file and outputs to stdout" test_gemini_reads_prompt

# --- test: gemini wrapper handles missing prompt file gracefully ---
test_gemini_missing_file() {
    create_gemini_mock "ok" >/dev/null
    ! PATH="$TMPDIR_BASE:$PATH" bash "$GEMINI_WRAPPER" "$TMPDIR_BASE/nonexistent.txt" 2>/dev/null
}
run_test "gemini wrapper handles missing prompt file gracefully" test_gemini_missing_file

# --- summary ---
echo ""
echo "results: $passed passed, $failed failed"
[[ "$failed" -eq 0 ]]
