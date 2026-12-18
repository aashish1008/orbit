# Installer quit / skip Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Quit (Ctrl+Q or `q`) at any installer question, and skip (`s`) the item a question belongs to.

**Architecture:** One reader `read_answer` in install.sh replaces every `read -r -u N`; quitting goes through `quit_installer`, which prints the partial summary. `run_step` and the choosers turn a skip into "skipped".

**Tech Stack:** bash, zsh.

**Spec:** `docs/superpowers/specs/2026-12-18-installer-quit-skip-design.md`

## Global Constraints

- Quit words: `q`, `quit` (any case) and Ctrl+Q (`\x11`); skip words: `s`, `skip`, only where `ANSWER_CAN_SKIP=1`.
- Exit status: 0 for quit, 130 for Ctrl+C.
- Messages: "Stopped." / "Nothing installed. Bye!"; summary lines "– <name> (skipped)", "– <name> (stopped)", "– <name> (not started)".
- Never `exit` from a step except through `quit_installer`.
- Branch `feat/installer-quit-skip`; Conventional Commits with bodies, no trailers.

## Review Focus

1. A real terminal: typed text echoes, backspace erases, arrow keys don't insert garbage, Enter submits.
2. The terminal's settings are restored after quit, Ctrl+C and normal end (stty).
3. Quit inside the git account questions leaves `~/.gitconfig`, `~/.ssh/config` and the accounts file unchanged.
4. Non-interactive runs (`YES=1`, `COMPONENTS`, no terminal) never block or change behaviour.
5. A skip in one step doesn't leak into the next (flag reset per step).

---

### Task 1: Reader, quit, skip and summary

**Files:** Modify `install.sh`, `tests/run_tests.sh`

**Interfaces:**
- Produces: `read_answer VAR FD` (0 = answer, 1 = EOF, 2 = skip), `quit_installer [message]`, `term_setup`, globals `ORBIT_SKIP`, `ANSWER_CAN_SKIP`, `STEPS_TODO`, `declare -A SKIPPED`.

- [ ] **Step 1: Failing tests** (TTY_IN answers, temp HOMEs):
  - `choose_claude_theme` with `q` → exit 0, output "Nothing installed"; with `$'\x11'` → same.
  - `choose_claude_theme` with `s` → `SELECTED[claude_statusline]` unset, `SKIPPED[claude_statusline]=1`; same for `choose_skill_packs`.
  - `choose_components` with `n`, `1`, `$'\x11'` → exit 0.
  - `run_step` of a fake step that asks (answer `q`) with `STEPS_TODO=(Fake Later)` and an earlier ✓ result → output has the ✓ line, "Fake (stopped)", "Later (not started)".
  - `run_step` of a fake step answering `s` → result "skipped"; the next step's `ORBIT_SKIP` is 0 (Review Focus 5).
  - Git accounts answering `2`, `n`, then `s` at the first label → step "skipped"; no accounts file, no `~/.ssh/config`, `.gitconfig` unchanged; with `q` instead → exit 0 and the same files unchanged (Review Focus 3).
  - SIGINT during a step → "Stopped" and exit 130.
- [ ] **Step 2: Run, expect FAIL.**
- [ ] **Step 3: Implement** the reader (tty: `read -rsn1`, Enter ends, `\x7f`/`\b` erase, `\e` + following bytes read with `-t 0.01` discarded, other control chars ignored; file: `read -r`), `term_setup` (`stty -g` saved, `stty -ixon` on `/dev/tty`, EXIT restores, INT → `quit_installer "Stopped (Ctrl+C)."` with 130), `quit_installer`, `run_step` changes, `SKIPPED` in the main loop's summary, `STEPS_TODO` filled in `main`. Replace every `read -r -u` in install.sh. Hints: chooser prompts end with `(s skip · q quit)`; git accounts prints it once; the component menu says `q or Ctrl+Q to quit`; `check_vscode_first` accepts `q`.
- [ ] **Step 4: Run tests, expect PASS** (`bash tests/run_tests.sh` → `0 failed`), and a pty check with `script` that Ctrl+Q quits the component menu and `stty -a` afterwards still shows `ixon` (Review Focus 1, 2).
- [ ] **Step 5: Commit** `feat(installer): quit or skip at any question`.

### Task 2: `orbit claude-theme` cancel, docs

**Files:** Modify `zsh/zshrc`, `README.md`, `CHANGELOG.md`, `CLAUDE.md`, `tests/run_tests.sh`

- [ ] **Step 1: Failing test:** `orbit claude-theme` answering `q` → output "Cancelled", conf theme unchanged.
- [ ] **Step 2: Run, expect FAIL. Step 3: implement** (`q`/`quit` → "Cancelled; nothing changed.", return 0; prompt says `(1-5, q to cancel)`).
- [ ] **Step 4: Docs:** README "What the installer asks" (a line on Ctrl+Q / q / s), CHANGELOG bullet, CLAUDE.md "Prompts must be visible and validated" rule: read answers with `read_answer`, never `read -r -u` directly.
- [ ] **Step 5: Run tests, expect PASS; commit** `feat(installer): cancel orbit claude-theme with q; document quit and skip`.
