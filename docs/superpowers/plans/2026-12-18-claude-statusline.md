# Claude status line themes Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Let orbit install one of five Claude Code status line designs, picked from a live preview in the installer or with `orbit claude-theme`.

**Architecture:** One Python script, `claude/statusline.py`, does everything: it renders the status line from Claude Code's stdin JSON (the normal mode), renders sample data (`--demo`), lists and picks themes, and writes the `statusLine` entry into `~/.claude/settings.json` (`--install`). `install.sh` and `zsh/zshrc` only call it. The chosen theme, currency and rate live in `~/.config/orbit/claude-statusline.conf`.

**Tech Stack:** Python 3 standard library; bash (install.sh, tests); zsh (`orbit` function).

**Spec:** `docs/superpowers/specs/2026-12-18-claude-statusline-design.md`

## Global Constraints

- Python 3 standard library only; no jq, no pip packages.
- Theme names, in menu order: `gruvbox boxed pills table gauge` (numbers 1–5).
- Gruvbox colours as 24-bit escapes: green `#b8bb26`, yellow `#fabd2f`, red `#fb4934`, orange `#fe8019`, aqua `#8ec07c`, blue `#83a598`, gray `#928374`, fg `#ebdbb2`, bg pills `#3c3836`.
- Percentage colour: green `< 50`, yellow `50 ≤ p < 80`, red `≥ 80`.
- Dates `DD/MM` (weekly reset shows `Mon 22/12 09:00`), times 24-hour, local time zone.
- Default currency `$`, rate `1`; conf keys `theme=`, `currency=`, `usd_rate=`.
- settings.json command, verbatim: `python3 ~/orbit/claude/statusline.py`.
- The script must never exit non-zero or print a traceback in render mode: any failure prints just the model name (or `Claude`).
- No personal data in the repo; `S$` is set only in the user's own conf file.
- Branch name `feat/claude-statusline-themes`; Conventional Commits with bodies, no trailers.

## Review Focus

1. **Empty or partial stdin** (first render before any reply: `context_window.used_percentage` is `null`, no `rate_limits`, tokens 0) → shows model, folder, branch; no `None`, no crash.
2. **API-key users** (no `rate_limits` key at all) → the 5h/week parts disappear in every theme, including the table's columns.
3. **Transcript repeats** (the same `message.id` appears on up to 5 lines with the same `usage`) → counted once; a missing or unreadable `transcript_path` → token parts hidden.
4. **settings.json with comments or other keys** (JSONC, or an existing non-orbit `statusLine`) → other keys kept, a `*.bak.<timestamp>` copy made, existing non-orbit status line replaced only after the backup.
5. **Folder that isn't a git repo, or a detached HEAD** → branch part hidden, or short commit hash shown.

---

### Task 1: Status line data and the gruvbox theme

**Files:**
- Create: `claude/statusline.py`
- Create: `tests/fixtures/statusline_input.json`, `tests/fixtures/statusline_transcript.jsonl`
- Modify: `tests/run_tests.sh` (new section "Claude status line")

**Interfaces:**
- Produces:
  - `load_conf(path: Path) -> dict` → keys `theme` (default `gruvbox`), `currency` (default `$`), `usd_rate` (float, default 1.0). Path: `$XDG_CONFIG_HOME` or `~/.config` + `/orbit/claude-statusline.conf`.
  - `collect(data: dict, conf: dict) -> Stats`, a dataclass with: `model: str`, `folder: str` (basename of `workspace.current_dir`), `branch: str|None`, `dirty: bool`, `ctx_pct: float|None`, `ctx_used: int|None`, `ctx_size: int|None`, `tok_in: int|None`, `tok_out: int|None`, `cost: float|None` (already converted), `currency: str`, `five_pct`, `five_reset: datetime|None`, `week_pct`, `week_reset: datetime|None`.
  - `THEMES: dict[str, Callable[[Stats], list[str]]]`, ordered as in Global Constraints; each returns the output lines.
  - `demo_stats(kind: str) -> Stats` for `normal` and `warning` (values from the mockup: Opus 5.5, orbit, release/1.0.1*, ctx 18% 36k/200k, in 1.2M out 45k, $3.42, 5h 23% resets in 2h13m, week 41% Mon 22/12 09:00; warning: main, 72% 144k/200k, in 8.9M out 310k, $24.10, 5h 91% 0h22m, week 86%).
  - CLI: `statusline.py` (reads stdin, prints conf theme); `--theme NAME` (override); `--demo normal|warning`.

- [ ] **Step 1: Write the fixtures.** `statusline_input.json`: model `Opus 5.5`, `workspace.current_dir` = a placeholder that the test replaces with a temp git repo, `cost.total_cost_usd` 3.42, `context_window` {used_percentage 18, total_input_tokens 36000, context_window_size 200000}, `rate_limits.five_hour` {23, now+7980 s}, `seven_day` {41, …}, `transcript_path` placeholder. `statusline_transcript.jsonl`: three assistant lines, two sharing `message.id` `m1` (usage input 1000, cache_read 500, cache_creation 0, output 200) and one `m2` (input 100, cache_read 0, cache_creation 400, output 50), plus one `user` line and one malformed line.

- [ ] **Step 2: Write the failing tests** in `tests/run_tests.sh` (`sl() { python3 claude/statusline.py "$@"; }`, input made by substituting the placeholders with `sed`, output stripped of `\e[...m` before matching):
  - `expect_has "status line shows the model" "Opus 5.5"`
  - `expect_has "… the folder" "<temp repo basename>"` and `"… the branch" "feat-x"` (repo made with `git init -b feat-x` + one commit)
  - `expect_has "… dirty marker" "feat-x*"` after `touch` + `git add` of a new file
  - `expect_has "… context" "18% (36k/200k)"`
  - `expect_has "transcript totals count each message once" "in 2.0k"` (1000+500+100+400 = 2000) and `"out 250"`
  - `expect_has "… cost" "\$3.42"`; with a conf `currency=S$` `usd_rate=1.35`: `"S\$4.62"`
  - `expect_has "… 5h" "5h 23%"` and `"2h13m"`
  - Review Focus 1: input with only `{"model":{"display_name":"Opus 5.5"}}` → exit 0, has `Opus 5.5`, no `None`
  - Review Focus 2: input without `rate_limits` → no `5h`, no `week`
  - Review Focus 3: `transcript_path` = missing file → no `in `, exit 0
  - Review Focus 5: current_dir = a non-repo temp folder → no branch icon
  - garbage stdin `not json` → exit 0, prints `Claude`

- [ ] **Step 3: Run** `bash tests/run_tests.sh 2>&1 | grep -A20 'Claude status line'`. Expected: these fail (script missing).

- [ ] **Step 4: Implement** `collect`, `load_conf`, `demo_stats`, number formatting (`fmt_tokens`: `<1000` plain, `k` with one decimal below 10k else none, `M` with one decimal or two below 10M as in mockup `1.25M`), `fmt_left(reset)` (`2h13m`, `0h22m`), the gruvbox theme (two lines, separators `│` gray, bar of 10 cells `■`/`□` coloured by percentage, ` ↻ ` before reset times) and the CLI. Transcript summing: dedupe by `message.id` keeping the last usage; tokens in = input + cache_creation + cache_read; cache in `~/.cache/orbit/statusline-<session_id>.json` as `{size, offset, seen_ids_usage}` and read only bytes past `offset`. Branch via `git -C dir branch --show-current` (fallback `rev-parse --short HEAD`), dirty via `git status --porcelain --untracked-files=no` non-empty; both with a 1 s timeout. Wrap `main()` in `try/except Exception` that prints the model name.

- [ ] **Step 5: Run tests.** Expected: the new section passes, whole suite `0 failed`; `python3 claude/statusline.py --demo warning` shows red 91% and 86%.

- [ ] **Step 6: Commit** `feat(installer): add claude status line script with gruvbox theme`.

### Task 2: The other four themes

**Files:**
- Modify: `claude/statusline.py`
- Modify: `tests/run_tests.sh`

**Interfaces:**
- Consumes: `Stats`, `THEMES`, `demo_stats`, the colour helpers from Task 1.
- Produces: `THEMES` with all five names.

- [ ] **Step 1: Write the failing tests:** for each of `boxed pills table gauge`, `--theme NAME --demo normal` exits 0 and contains `Opus 5.5` and `\$3.42`; `boxed` output has 3 lines starting with `╭`, `│`, `╰`; `table` has 2 lines, the first containing `MODEL` and `CONTEXT`; `table` without rate limits (Review Focus 2) has no `5-HOUR` column; `gauge --demo warning` line 2 contains the red escape `38;2;251;73;52`; an unknown `--theme nope` falls back to gruvbox and exits 0.
- [ ] **Step 2: Run, expect FAIL.**
- [ ] **Step 3: Implement** the four renderers per the mockup. Pills: each part as ` text ` on a background colour between `` and `` caps (powerline round glyphs U+E0B6/U+E0B4); context/5h/week pills use their percentage colour as background with dark text `#282828`. Table: column widths = max(label, value) + 3. Gauge: 10-cell bar of `▰`, each filled cell coloured by the percentage *at that cell* (cell i covers (i+1)*10%), empty cells `▱` gray.
- [ ] **Step 4: Run tests, expect PASS; eyeball** `for t in gruvbox boxed pills table gauge; do python3 claude/statusline.py --theme $t --demo normal; echo; done`.
- [ ] **Step 5: Commit** `feat(installer): add boxed, pills, table and gauge status line themes`.

### Task 3: Picking and installing a theme

**Files:**
- Modify: `claude/statusline.py`
- Modify: `tests/run_tests.sh`

**Interfaces:**
- Produces CLI:
  - `--list` prints each theme as `N) name` followed by its `--demo normal` render, indented 5 spaces.
  - `--set THEME` (name or 1–5) writes `theme=` into the conf, keeping other keys; exits 2 with `unknown theme` on a bad value.
  - `--install` sets `statusLine = {"type":"command","command":"python3 ~/orbit/claude/statusline.py","padding":0}` in `~/.claude/settings.json` (creates it if missing), saving `settings.json.bak.<YYYYmmddHHMMSS>` first when it exists and changes; prints `already set` and writes nothing when it is already identical.
  - `--check` exits 0 when settings.json has orbit's command, 1 otherwise (for doctor).
- Reuses `load_jsonc` from `windows/configure_windows_apps.py` by import (`sys.path` insert of `../windows`), not a copy.

- [ ] **Step 1: Failing tests** (temp HOME): `--set 3` → conf has `theme=pills`; `--set nope` → exit 2; `--install` on a settings.json containing `// comment` and `{"model":"opus","statusLine":{"type":"command","command":"other"}}` → `model` kept, command is orbit's, one `.bak.` file exists (Review Focus 4); second `--install` → no new `.bak.`; `--check` → 0, and 1 on an empty HOME.
- [ ] **Step 2: Run, expect FAIL.**
- [ ] **Step 3: Implement** the four options.
- [ ] **Step 4: Run tests, expect PASS.**
- [ ] **Step 5: Commit** `feat(installer): pick and install claude status line themes`.

### Task 4: Installer component, `orbit claude-theme`, doctor and docs

**Files:**
- Modify: `install.sh`, `zsh/zshrc`, `bin/orbit-doctor`, `tests/run_tests.sh`, `README.md`, `CHANGELOG.md`, `CLAUDE.md`

**Interfaces:**
- Consumes: `statusline.py --list/--set/--install/--check`.
- Produces: component key `claude_statusline`; `choose_claude_theme` (reads `CLAUDE_THEME` or asks on fd 4, `Which one? (1-5): `, validated); `install_claude_statusline`; zsh `orbit claude-theme [N|name]`.

- [ ] **Step 1: Failing tests:** `CLAUDE_THEME=gauge INSTALL_SH_NO_MAIN=1 … choose_claude_theme; install_claude_statusline` in a temp HOME with a stub `claude` on PATH → conf `theme=gauge`, settings has orbit's command; scripted answers `9` then `2` via `TTY_IN` → picks `boxed`; `orbit --help` lists `claude-theme`; `orbit claude-theme 4` in a temp HOME sets `theme=table`; doctor on a HOME with a stub `claude` and no status line → output has `status line`.
- [ ] **Step 2: Run, expect FAIL.**
- [ ] **Step 3: Implement.** Component after `claude_skills` in all four maps; `NAME` "Claude status line", `DESC` "5 designs for Claude Code's bottom bar (model, context, cost, limits)"; soft warning when picked without `claude_code` (like `claude_skills`); `main` calls `choose_claude_theme` right after `choose_skill_packs`; with `YES=1`/`COMPONENTS` and no `CLAUDE_THEME`, default `gruvbox`. `install_claude_statusline` fails with `log_err` + "re-run … pick N" when `claude` is missing (same wording as `install_claude_skills`). zsh: `claude-theme)` with no argument runs `--list`, asks `Which one? (1-5): `, then `--set` + `--install`; with an argument, `--set` + `--install`; prints "start a new claude session to see it" only when settings changed (status line updates live otherwise). Doctor in `check_tools`: when `claude` exists, `ok "Claude status line: <theme>"` if `--check` passes, else `warn … fix: orbit claude-theme`.
- [ ] **Step 4: Docs.** README "What you get" row, `COMPONENTS` key list, "Everyday use" row `orbit claude-theme`, a short "Claude status line" section with the five names and the conf file (`currency=S$`, `usd_rate=1.35` as an example of another currency), and that limits show only on Pro/Max/Ultra; CHANGELOG bullet under 1.1.0; CLAUDE.md component order line and repo-map line for `claude/statusline.py`.
- [ ] **Step 5: Run the full suite,** expect `0 failed`; shellcheck clean.
- [ ] **Step 6: Commit** `feat(installer): add claude status line component and orbit claude-theme`, merge into `release/1.1.0`, push both branches.

Out of scope: narrow-terminal trimming (Claude Code doesn't pass the width; the pills line is allowed to run long).
