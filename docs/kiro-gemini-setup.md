# Kiro + Gemini Provider Setup

Use Kiro CLI for task execution and internal reviews (replacing Claude Code), and Gemini CLI for external code review (replacing Codex). Both integrate via ralphex's existing extension points — no Go code changes needed.

## Prerequisites

### Kiro CLI

Install the Kiro CLI following instructions at the [Kiro documentation](https://kiro.dev). Verify installation:

```bash
kiro-cli --version
```

### Gemini CLI

Install the Gemini CLI following instructions at the [Gemini CLI documentation](https://github.com/google-gemini/gemini-cli). Verify installation:

```bash
gemini --version
```

### jq

The Kiro wrapper requires `jq` for JSON construction. It is included in ralphex Docker images and available on most systems:

```bash
# macOS
brew install jq

# Debian/Ubuntu
sudo apt-get install jq

# verify
jq --version
```

## Configuration

### Using both Kiro and Gemini together

Add to `~/.config/ralphex/config` or `.ralphex/config`:

```ini
# use kiro for task execution and internal reviews
claude_command = /path/to/scripts/kiro-as-claude.sh
claude_args =

# use gemini for external code review
external_review_tool = custom
custom_review_script = /path/to/scripts/gemini-review.sh
```

Replace `/path/to/scripts/` with the actual path to your ralphex installation's `scripts/` directory.

### Using Kiro only (with default external review)

```ini
claude_command = /path/to/scripts/kiro-as-claude.sh
claude_args =
```

### Using Gemini only (with default Claude for tasks)

```ini
external_review_tool = custom
custom_review_script = /path/to/scripts/gemini-review.sh
```

## Environment Variables

### Kiro wrapper (`kiro-as-claude.sh`)

| Variable | Default | Description |
|---|---|---|
| `KIRO_MODEL` | (kiro default) | Model to use with kiro-cli |
| `KIRO_TRUST_TOOLS` | unset | Set to `1` to add `--trust-tools` flag, allowing kiro to use tools without confirmation |
| `KIRO_VERBOSE` | `0` | Set to `1` to print debug info (prompt length, command args) to stderr |

### Gemini wrapper (`gemini-review.sh`)

| Variable | Default | Description |
|---|---|---|
| `GEMINI_MODEL` | (gemini default) | Model to use with gemini CLI (passed via `-m` flag) |
| `GEMINI_VERBOSE` | `0` | Set to `1` to print debug info (prompt file, prompt length) to stderr |

## Example Usage

```bash
# run full workflow with kiro for tasks and gemini for external review
KIRO_TRUST_TOOLS=1 ralphex docs/plans/feature.md

# run with a specific kiro model
KIRO_MODEL=my-model ralphex docs/plans/feature.md

# run external review only with gemini
GEMINI_MODEL=gemini-2.5-pro ralphex --external-only

# review-only mode (kiro handles internal reviews)
ralphex --review

# enable verbose output for debugging
KIRO_VERBOSE=1 GEMINI_VERBOSE=1 ralphex docs/plans/feature.md
```

## How It Works

### Kiro wrapper

The `kiro-as-claude.sh` script:

1. Extracts the prompt from the `-p` flag (ignores all other flags)
2. Invokes `kiro-cli chat --no-interactive` with the prompt
3. Converts each line of plain text output into a Claude-compatible `content_block_delta` JSON event
4. Detects non-zero exit codes and emits a `<<<RALPHEX:TASK_FAILED>>>` signal
5. Emits a `result` event to signal end of execution

Signals like `<<<RALPHEX:ALL_TASKS_DONE>>>` and `<<<RALPHEX:TASK_FAILED>>>` pass through in the text and are detected automatically by ralphex's executor.

### Gemini wrapper

The `gemini-review.sh` script follows the standard custom review interface:

1. Receives prompt file path as its single argument
2. Reads prompt content from the file
3. Invokes `gemini` with the prompt content
4. Outputs review findings directly to stdout (plain text)
5. ralphex passes the output to Claude for evaluation and fixing

## Docker Usage

When running in Docker, mount the wrapper scripts as read-only volumes:

```bash
RALPHEX_EXTRA_VOLUMES="/path/to/scripts/kiro-as-claude.sh:/scripts/kiro-as-claude.sh:ro,/path/to/scripts/gemini-review.sh:/scripts/gemini-review.sh:ro"
```

Ensure `kiro-cli`, `gemini`, and `jq` are available inside the container.

## Troubleshooting

### Kiro wrapper produces no output

- Run the wrapper manually to verify: `scripts/kiro-as-claude.sh -p "say hello"`
- Check that `kiro-cli` is in your PATH
- Enable verbose mode: `KIRO_VERBOSE=1 scripts/kiro-as-claude.sh -p "say hello"`
- Verify `jq` is installed: `jq --version`

### Signals not detected

- Kiro must follow ralphex prompt instructions to emit `<<<RALPHEX:ALL_TASKS_DONE>>>` or `<<<RALPHEX:TASK_FAILED>>>` signals
- Test manually with a prompt that includes signal instructions
- Some models may not follow signal instructions consistently — use a capable model

### Gemini wrapper exits with error

- Check that `gemini` is in your PATH and authenticated
- Verify the prompt file exists and is readable
- Enable verbose mode: `GEMINI_VERBOSE=1 scripts/gemini-review.sh /path/to/prompt.txt`

### Unknown flags warning from kiro-cli

This is expected. ralphex may pass Claude-specific flags (like `--dangerously-skip-permissions`) to the wrapper. The wrapper's argument parser ignores all unknown flags — these warnings come from kiro-cli itself if any leak through. Check that `claude_args =` (empty) is set in config to minimize this.

### Config fallback behavior

Setting `claude_args =` (empty) in config may not clear the embedded default due to config fallback. The wrapper handles this gracefully by ignoring unknown flags, but if you see unexpected flags being passed, verify your config file has the setting uncommented.
