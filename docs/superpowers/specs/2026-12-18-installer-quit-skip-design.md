# Installer: quit or skip at any question: design (18/12/2026)

## Why

Only the first menu could be left (`q`). After picking items, every later
question (skill packs, status line design, git accounts, "press Enter once
the key is added") had no way out but Ctrl+C, which kills the installer
mid-step.

## What the user gets

- At **every** question: **Ctrl+Q** (instant, no Enter) or typing `q` quits.
- At questions that belong to one item (skill packs, status line design, git
  accounts, add-key pause): typing `s` skips that item and the install
  carries on with the rest.
- Quitting prints "Stopped." and a summary: ✓/✗ done so far, the step that
  was stopped, and the items not started. Before anything installed:
  "Nothing installed. Bye!"
- Skipped items show as "– <item> (skipped)" in the summary.
- Ctrl+C while something installs stops cleanly with the same summary (exit 130).
- Git account questions all come before anything is written, so skipping or
  quitting there leaves git and SSH settings untouched.
- `orbit claude-theme`: `q` cancels without changing anything.

## How it's built

- One reader, `read_answer VAR FD`, used by every prompt in install.sh. On a
  terminal it reads key by key (echoing, with backspace), so Ctrl+Q acts at
  once; with `TTY_IN` pointing at a file (tests) it reads lines and treats
  `\x11` in a line as Ctrl+Q.
- The terminal's XON/XOFF (`ixon`) is switched off while the installer runs,
  so Ctrl+Q reaches it, and restored on exit.
- Skip sets `ORBIT_SKIP=1` and returns non-zero; `run_step` and the
  pre-install choosers turn that into "skipped" instead of "failed".
  `s` only skips where `ANSWER_CAN_SKIP=1` (inside steps and item choosers).
- Spike (pty via `script`): with `stty -ixon`, `read -rsn1` receives `\x11`
  immediately; backspace and Enter behave.

## Approaches considered

- **Shared key-by-key reader (picked):** instant Ctrl+Q, one place to change.
- Line reads only: Ctrl+Q would need Enter after it.
- readline `bind`: not available for `read -u fd` in a script.

## Follow-up (20/12/2026)

herdr keeps Ctrl+Q for itself, so prompts advertise **Ctrl+C** (which already
quit cleanly at questions); Ctrl+Q still works elsewhere. All minor review
findings were fixed: Ctrl+U / Ctrl+W, wide-character and C-locale backspace,
Ctrl+Q with stdin redirected, keys typed during a long step dropped, `s` at
"Try again?" skips adding keys, the answer file closed after each step.

## Non-goals

Ctrl+Q while a download or apt runs (would need every step rebuilt); Ctrl+C covers that.

## Rulings

- The `(s skip · q quit)` hint is shown on the chooser prompts and once at the
  top of the git account questions, not after every one of its answers, to
  keep those lines readable. A single `s` can no longer be an answer to those
  questions (e.g. an account label `s`).
