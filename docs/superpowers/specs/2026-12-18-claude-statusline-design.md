# Claude status line themes: design (18/12/2026)

## Why

A new machine should get the whole Claude Code setup from orbit in one go,
including the status line (the bar under Claude Code's input), the same way
it gets the shell prompt theme.

## What the user sees

- **Installer:** a new component `claude_statusline` ("Claude status line"),
  after `claude_skills`. When picked, it prints the five designs below with
  sample numbers and asks `Which one? (1-5)` early (with the other questions),
  so the install runs unattended. `CLAUDE_THEME=<1-5|name>` answers it.
- **Later:** `orbit claude-theme` shows the designs again and asks;
  `orbit claude-theme 3` (or a name) switches straight away.
- **Designs** (all Gruvbox colours, from the mockup):
  1. `gruvbox`: two lines; model, folder, branch, context bar on line 1;
     tokens, cost, 5-hour and weekly limits with reset times on line 2.
  2. `boxed`: a three-line card drawn with box characters.
  3. `pills`: one line of coloured rounded pills.
  4. `table`: a label row above a value row.
  5. `gauge`: two lines; bars whose blocks shift green → yellow → red as they fill.

## Rules

- Data comes from the JSON Claude Code sends on stdin: `model.display_name`,
  `workspace.current_dir`, `cost.total_cost_usd`,
  `context_window.{used_percentage,total_input_tokens,context_window_size}`,
  `rate_limits.{five_hour,seven_day}.{used_percentage,resets_at}`.
- Session token totals (in / out / Σ) are summed from `transcript_path`
  (each assistant message's `usage`), cached by file size and offset in
  `~/.cache/orbit/` so each refresh reads only new lines.
- Branch: `git branch --show-current` in the current folder, `*` when dirty.
- Colours by percentage: green < 50, yellow 50–80, red ≥ 80.
- Missing data hides its part: limits (API-key users), branch (no repo),
  tokens before the first reply. The script never errors out; on bad input
  it prints the model name only.
- Dates DD/MM, times 24-hour.
- Cost: `$` by default. `~/.config/orbit/claude-statusline.conf` (key=value)
  can set `currency=S$` and `usd_rate=1.35`; the file also stores `theme=`.

## How it's built

- `claude/statusline.py` (Python 3, standard library only; orbit already
  needs python3). `--theme NAME --demo [normal|warning]` renders sample
  data, for the picker and the tests.
- Claude Code's `~/.claude/settings.json` gets
  `"statusLine": {"type": "command", "command": "python3 ~/orbit/claude/statusline.py"}`,
  written by a small helper in the same script (`--install`), with a
  `*.bak.<timestamp>` copy first. Other settings are left alone.
- The theme lives in the conf file, so switching doesn't touch settings.json.
- `orbit doctor`: warns when Claude Code is installed but the status line
  isn't orbit's, or the script is missing.

## Approaches considered

- **Python script (picked):** JSON parsing, colour maths and box drawing
  are simple; no new dependency.
- Bash + jq: faster start-up, but needs jq and gets unreadable for five
  layouts and transcript summing.
- Per-theme scripts: duplicated data code in five places.

## Non-goals

- No live currency rates (fixed rate in the conf file).
- No per-project themes.

## Left to the builder

Exact spacing and glyphs within each design, the bar width (10 cells), and
how narrow terminals are handled (drop the least important parts first).
