# Kiro + Gemini Provider Wrappers

## Overview

Add wrapper scripts to run ralphex with Kiro CLI (replacing Claude Code for task execution and internal reviews) and Gemini CLI (replacing Codex for external review). Uses existing `claude_command`/`claude_args` and `custom_review_script` extension points — no changes to ralphex Go code needed.

## Context

- ralphex supports replacing Claude via `claude_command` / `claude_args` with a wrapper that emits compatible stream-json events (see `docs/custom-providers.md`, `scripts/codex-as-claude.sh`)
- ralphex supports custom external review scripts via `external_review_tool = custom` and `custom_review_script` config
- Kiro CLI is not a drop-in Claude replacement — output must be adapted into ralphex's expected stream protocol
- Gemini integration is simpler: script receives prompt file, outputs review findings to stdout
- files/components involved: `scripts/`, `docs/`, `pkg/config/defaults/config`
- reference wrapper: `scripts/codex-as-claude.sh` (existing codex-to-claude stream adapter)

## Design Decisions

**Kiro wrapper (`scripts/kiro-as-claude.sh`):**
- Invokes `kiro-cli chat --no-interactive` with prompt from ralphex
- Converts plain text output into Claude-compatible stream-json format
- Preserves completion/failure markers: `<<<RALPHEX:COMPLETED>>>`, `<<<RALPHEX:FAILED>>>`
- Ignores unknown flags gracefully (same pattern as `codex-as-claude.sh`)
- Env vars: `KIRO_MODEL`, `KIRO_TRUST_TOOLS`, `KIRO_VERBOSE`

**Gemini wrapper (`scripts/gemini-review.sh`):**
- Receives prompt file path as single argument (standard custom review interface)
- Invokes Gemini CLI with prompt content
- Outputs review findings to stdout
- Env vars: `GEMINI_MODEL`, `GEMINI_VERBOSE`

**Config (no code changes, user config only):**
- `claude_command = /path/to/kiro-as-claude.sh`
- `claude_args =` (empty, wrapper handles its own args)
- `external_review_tool = custom`
- `custom_review_script = /path/to/gemini-review.sh`

## Development Approach

- **testing approach**: Regular (code first, then tests)
- complete each task fully before moving to the next
- first version should optimize for reliability, not fancy streaming
- wrappers are standalone shell scripts — test with `bash -n` for syntax and manual integration tests
- **CRITICAL: every task MUST include tests** for parsing and protocol conversion
- **CRITICAL: all tests must pass before starting next task**

## Tasks

### Task 1: Create Kiro Wrapper Script

**Files:**
- Create: `scripts/kiro-as-claude.sh`

- [x] study `scripts/codex-as-claude.sh` for stream-json output format and flag handling patterns
- [x] create `kiro-as-claude.sh` with same arg parsing pattern (ignore unknown flags via `*) shift ;;`)
- [x] extract prompt from `-p` flag (same interface as codex wrapper)
- [x] invoke `kiro-cli chat --no-interactive` with extracted prompt
- [x] add `--trust-tools` flags if `KIRO_TRUST_TOOLS` is set
- [x] convert plain text stdout into stream-json events (`{"type":"assistant","content":[{"type":"text","text":"..."}]}`)
- [x] detect and emit `<<<RALPHEX:COMPLETED>>>` and `<<<RALPHEX:FAILED>>>` signals in output
- [x] handle non-zero exit codes — emit failure signal and exit cleanly
- [x] support `KIRO_MODEL`, `KIRO_TRUST_TOOLS`, `KIRO_VERBOSE` env vars
- [x] add `bash -n` syntax validation
- [x] test with mock kiro-cli (simple echo script) to verify stream-json output format
- [x] verify signal detection works end-to-end

### Task 2: Create Gemini Review Wrapper Script

**Files:**
- Create: `scripts/gemini-review.sh`

- [x] create `gemini-review.sh` following custom review script interface (single arg: prompt file path)
- [x] read prompt content from provided file path
- [x] invoke Gemini CLI with prompt content
- [x] output review findings to stdout (plain text, ralphex passes to Claude for evaluation)
- [x] handle non-zero exit codes — output error message and exit cleanly
- [x] support `GEMINI_MODEL`, `GEMINI_VERBOSE` env vars
- [x] add `bash -n` syntax validation
- [x] test with mock gemini CLI to verify output format

### Task 3: Add Integration Tests

**Files:**
- Create: `scripts/test-kiro-wrapper.sh`

- [x] create test script that validates kiro wrapper with a mock kiro-cli
- [x] test: prompt extraction from `-p` flag
- [x] test: stream-json output format matches Claude protocol
- [x] test: COMPLETED signal detected and emitted
- [x] test: FAILED signal detected and emitted
- [x] test: unknown flags are ignored gracefully
- [x] test: non-zero exit code produces failure signal
- [x] test: gemini wrapper reads prompt file and outputs to stdout
- [x] test: gemini wrapper handles missing prompt file gracefully
- [x] run all tests — must pass before next task

### Task 4: Add Documentation

**Files:**
- Create: `docs/kiro-gemini-setup.md`
- Modify: `docs/custom-providers.md`

- [ ] create `docs/kiro-gemini-setup.md` with:
  - prerequisites (kiro-cli, gemini CLI installation)
  - step-by-step configuration instructions
  - example config file snippet
  - env vars reference table
  - troubleshooting common issues
- [ ] update `docs/custom-providers.md` to reference kiro wrapper as another example
- [ ] add example usage commands

### Task 5: Final Validation

- [ ] run `bash -n scripts/kiro-as-claude.sh` — no syntax errors
- [ ] run `bash -n scripts/gemini-review.sh` — no syntax errors
- [ ] run integration test script
- [ ] test kiro wrapper with actual kiro-cli (if available) on toy project
- [ ] test gemini wrapper with actual gemini CLI (if available) on toy project
- [ ] verify `ralphex` runs full workflow with both wrappers configured
- [ ] move plan to `docs/plans/completed/`
