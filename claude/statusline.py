#!/usr/bin/env python3
"""orbit's Claude Code status line.

Claude Code runs this after each update and sends a JSON description of the
session on stdin; whatever it prints becomes the status line.

  statusline.py                      render from stdin with the theme in the conf file
  statusline.py --theme NAME         render with another theme
  statusline.py --demo normal|warning [--theme NAME]   render sample numbers

Settings live in ~/.config/orbit/claude-statusline.conf (key=value):
  theme=gruvbox      gruvbox, boxed, pills, table or gauge
  currency=$         shown before the cost
  usd_rate=1         Claude reports cost in US dollars; multiply by this

Standard library only. In render mode it never fails: on any error it prints
the model name, so Claude Code always has something to show.
"""
from __future__ import annotations

import argparse
import json
import os
import subprocess
import sys
from dataclasses import dataclass
from datetime import datetime, timedelta
from pathlib import Path
from typing import Callable

# ---------- colours (Gruvbox) ----------------------------------------------------------


def _rgb(hex_colour: str) -> tuple[int, int, int]:
    h = hex_colour.lstrip("#")
    return int(h[0:2], 16), int(h[2:4], 16), int(h[4:6], 16)


GREEN, YELLOW, RED, ORANGE = "#b8bb26", "#fabd2f", "#fb4934", "#fe8019"
AQUA, BLUE, PURPLE, GRAY, FG = "#8ec07c", "#83a598", "#d3869b", "#928374", "#ebdbb2"
PILL_BG, DARK = "#3c3836", "#282828"
RESET = "\x1b[0m"


def fg(colour: str, text: str) -> str:
    r, g, b = _rgb(colour)
    return f"\x1b[38;2;{r};{g};{b}m{text}{RESET}"


def bg(colour: str, text_colour: str, text: str) -> str:
    r, g, b = _rgb(colour)
    tr, tg, tb = _rgb(text_colour)
    return f"\x1b[48;2;{r};{g};{b}m\x1b[38;2;{tr};{tg};{tb}m{text}{RESET}"


def pct_colour(p: float) -> str:
    return GREEN if p < 50 else YELLOW if p < 80 else RED


ICON_FOLDER, ICON_BRANCH, ICON_RESET = "\uf114", "\ue725", "\u21bb"

# ---------- settings ---------------------------------------------------------------------

THEME_NAMES = ["gruvbox", "boxed", "pills", "table", "gauge"]


def conf_path() -> Path:
    base = os.environ.get("XDG_CONFIG_HOME") or str(Path.home() / ".config")
    return Path(base) / "orbit" / "claude-statusline.conf"


def load_conf(path: Path) -> dict:
    conf = {"theme": "gruvbox", "currency": "$", "usd_rate": 1.0}
    try:
        lines = path.read_text(encoding="utf-8").splitlines()
    except OSError:
        return conf
    for line in lines:
        line = line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        key, value = (x.strip() for x in line.split("=", 1))
        if key == "usd_rate":
            try:
                conf["usd_rate"] = float(value)
            except ValueError:
                pass
        elif key in ("theme", "currency"):
            conf[key] = value
    return conf


# ---------- data ----------------------------------------------------------------------------


@dataclass
class Stats:
    model: str = "Claude"
    folder: str | None = None
    branch: str | None = None
    dirty: bool = False
    ctx_pct: float | None = None
    ctx_used: int | None = None
    ctx_size: int | None = None
    tok_in: int | None = None
    tok_out: int | None = None
    cost: float | None = None
    currency: str = "$"
    five_pct: float | None = None
    five_reset: datetime | None = None
    week_pct: float | None = None
    week_reset: datetime | None = None


def _get(d: dict, *path):
    for key in path:
        if not isinstance(d, dict):
            return None
        d = d.get(key)
    return d


def _num(x) -> float | None:
    return float(x) if isinstance(x, (int, float)) and not isinstance(x, bool) else None


def git_branch(folder: str) -> tuple[str | None, bool]:
    def run(*args: str) -> str:
        r = subprocess.run(["git", "-C", folder, *args], capture_output=True, text=True, timeout=1)
        return r.stdout.strip() if r.returncode == 0 else ""

    try:
        branch = run("branch", "--show-current") or run("rev-parse", "--short", "HEAD")
        if not branch:
            return None, False
        return branch, bool(run("status", "--porcelain", "--untracked-files=no"))
    except (OSError, subprocess.SubprocessError):
        return None, False


def cache_dir() -> Path:
    base = os.environ.get("XDG_CACHE_HOME") or str(Path.home() / ".cache")
    return Path(base) / "orbit"


def transcript_tokens(transcript: str, session: str) -> tuple[int, int] | None:
    """Session totals (in, out) from the transcript. Each reply can appear on several
    lines with the same message id and usage, so each id counts once. Remembers how far
    it read in a cache file, so each refresh reads only the new lines."""
    path = Path(transcript)
    try:
        size = path.stat().st_size
    except OSError:
        return None
    cache = cache_dir() / f"statusline-{''.join(c for c in session if c.isalnum() or c in '-_') or 'x'}.json"
    state = {"path": transcript, "offset": 0, "usage": {}}
    try:
        saved = json.loads(cache.read_text())
        if saved.get("path") == transcript and saved.get("offset", 0) <= size:
            state = saved
    except (OSError, ValueError):
        pass
    with path.open("rb") as f:
        f.seek(state["offset"])
        chunk = f.read()
    end = chunk.rfind(b"\n") + 1  # only whole lines; the rest is read next time
    for raw in chunk[:end].splitlines():
        try:
            msg = json.loads(raw).get("message") or {}
        except (ValueError, AttributeError):
            continue
        usage = msg.get("usage") if isinstance(msg, dict) else None
        if not isinstance(usage, dict) or not msg.get("id"):
            continue
        tin = sum(int(usage.get(k) or 0) for k in ("input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens"))
        state["usage"][msg["id"]] = [tin, int(usage.get("output_tokens") or 0)]
    state["offset"] += end
    try:
        cache.parent.mkdir(parents=True, exist_ok=True)
        cache.write_text(json.dumps(state))
    except OSError:
        pass
    if not state["usage"]:
        return None
    return sum(u[0] for u in state["usage"].values()), sum(u[1] for u in state["usage"].values())


def collect(data: dict, conf: dict) -> Stats:
    s = Stats(currency=conf["currency"])
    s.model = _get(data, "model", "display_name") or _get(data, "model", "id") or "Claude"
    cwd = _get(data, "workspace", "current_dir") or data.get("cwd")
    if cwd:
        s.folder = os.path.basename(os.path.normpath(cwd)) or cwd
        s.branch, s.dirty = git_branch(cwd)
    cw = data.get("context_window") or {}
    s.ctx_used, s.ctx_size = _num(cw.get("total_input_tokens")), _num(cw.get("context_window_size"))
    s.ctx_pct = _num(cw.get("used_percentage"))
    if s.ctx_pct is None and s.ctx_used and s.ctx_size:
        s.ctx_pct = s.ctx_used * 100 / s.ctx_size
    if s.ctx_used is not None:
        s.ctx_used = int(s.ctx_used)
    if s.ctx_size is not None:
        s.ctx_size = int(s.ctx_size)
    if data.get("transcript_path"):
        totals = transcript_tokens(str(data["transcript_path"]), str(data.get("session_id") or ""))
        if totals:
            s.tok_in, s.tok_out = totals
    usd = _num(_get(data, "cost", "total_cost_usd"))
    if usd is not None:
        s.cost = usd * conf["usd_rate"]
    for window, pct_attr, reset_attr in (("five_hour", "five_pct", "five_reset"), ("seven_day", "week_pct", "week_reset")):
        pct = _num(_get(data, "rate_limits", window, "used_percentage"))
        if pct is None:
            continue
        setattr(s, pct_attr, pct)
        reset = _num(_get(data, "rate_limits", window, "resets_at"))
        if reset is not None:
            setattr(s, reset_attr, datetime.fromtimestamp(reset))
    return s


def demo_stats(kind: str = "normal") -> Stats:
    now = datetime.now()
    monday = (now + timedelta(days=(7 - now.weekday()) % 7 or 7)).replace(hour=9, minute=0, second=0, microsecond=0)
    if kind == "warning":
        return Stats("Opus 5.5", "orbit", "main", False, 72, 144_000, 200_000, 8_900_000, 310_000, 24.10, "$",
                     91, now + timedelta(minutes=22, seconds=30), 86, monday)
    return Stats("Opus 5.5", "orbit", "release/1.0.1", True, 18, 36_000, 200_000, 1_200_000, 45_000, 3.42, "$",
                 23, now + timedelta(hours=2, minutes=13, seconds=30), 41, monday)


# ---------- formatting ------------------------------------------------------------------------


def fmt_tokens(n: int | float) -> str:
    n = int(n)
    if n < 1000:
        return str(n)
    if n < 10_000:
        return f"{n / 1000:.1f}k"
    if n < 1_000_000:
        return f"{n // 1000}k"
    if n < 10_000_000:
        return f"{n / 1e6:.2f}".rstrip("0").rstrip(".") + "M"
    return f"{n / 1e6:.1f}".rstrip("0").rstrip(".") + "M"


def fmt_left(when: datetime) -> str:
    minutes = max(0, int((when - datetime.now()).total_seconds() // 60))
    return f"{minutes // 60}h{minutes % 60:02d}m"


def fmt_day(when: datetime) -> str:
    return when.strftime("%a %d/%m")


def fmt_pct(p: float) -> str:
    return fg(pct_colour(p), f"{p:.0f}%")


def fmt_cost(s: Stats) -> str:
    return f"{s.currency}{s.cost:.2f}"


def bar(p: float, cells: int = 10, full: str = "\u25a0", empty: str = "\u25a1") -> str:
    filled = max(0, min(cells, round(p / 100 * cells)))
    return fg(pct_colour(p), full * filled) + fg(GRAY, empty * (cells - filled))


def branch_text(s: Stats) -> str:
    return s.branch + ("*" if s.dirty else "")


# ---------- themes: each returns the lines to print -----------------------------------------------

SEP = fg(GRAY, " \u2502 ")


def theme_gruvbox(s: Stats) -> list[str]:
    top = [fg(YELLOW, s.model)]
    if s.folder:
        top.append(fg(AQUA, f"{ICON_FOLDER} {s.folder}"))
    if s.branch:
        top.append(fg(YELLOW, f"{ICON_BRANCH} {branch_text(s)}"))
    if s.ctx_pct is not None:
        ctx = fg(FG, "ctx ") + bar(s.ctx_pct) + " " + fmt_pct(s.ctx_pct)
        if s.ctx_used is not None and s.ctx_size:
            ctx += fg(GRAY, f" ({fmt_tokens(s.ctx_used)}/{fmt_tokens(s.ctx_size)})")
        top.append(ctx)
    bottom = []
    if s.tok_in is not None:
        bottom.append(fg(GREEN, f"\u2191 in {fmt_tokens(s.tok_in)}") + " " + fg(PURPLE, f"\u2193 out {fmt_tokens(s.tok_out or 0)}")
                      + " " + fg(YELLOW, f"\u03a3 {fmt_tokens(s.tok_in + (s.tok_out or 0))}"))
    if s.cost is not None:
        bottom.append(fg(ORANGE, fmt_cost(s)))
    if s.five_pct is not None:
        part = fg(FG, "5h ") + fmt_pct(s.five_pct)
        if s.five_reset:
            part += fg(GRAY, f" {ICON_RESET} {fmt_left(s.five_reset)} ({s.five_reset:%H:%M})")
        bottom.append(part)
    if s.week_pct is not None:
        part = fg(FG, "week ") + fmt_pct(s.week_pct)
        if s.week_reset:
            part += fg(GRAY, f" {ICON_RESET} {fmt_day(s.week_reset)} {s.week_reset:%H:%M}")
        bottom.append(part)
    return [SEP.join(top)] + ([SEP.join(bottom)] if bottom else [])


THEMES: dict[str, Callable[[Stats], list[str]]] = {
    "gruvbox": theme_gruvbox,
}


def render(s: Stats, theme: str) -> str:
    return "\n".join(THEMES.get(theme, theme_gruvbox)(s))


# ---------- command line ------------------------------------------------------------------------------


def main(argv: list[str]) -> int:
    ap = argparse.ArgumentParser(description="orbit's Claude Code status line")
    ap.add_argument("--theme", help="theme to use instead of the one in the conf file")
    ap.add_argument("--demo", choices=["normal", "warning"], help="render sample numbers")
    args = ap.parse_args(argv)
    conf = load_conf(conf_path())
    theme = args.theme or conf["theme"]
    if args.demo:
        s = demo_stats(args.demo)
        s.currency = conf["currency"]
        print(render(s, theme))
        return 0
    model = "Claude"
    try:
        data = json.loads(sys.stdin.read() or "{}")
        if not isinstance(data, dict):
            raise ValueError("not an object")
        model = _get(data, "model", "display_name") or model
        print(render(collect(data, conf), theme))
    except Exception:  # never break Claude Code's status line
        print(model)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
