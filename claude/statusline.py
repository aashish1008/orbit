#!/usr/bin/env python3
"""orbit's Claude Code status line.

Claude Code runs this after each update and sends a JSON description of the
session on stdin; whatever it prints becomes the status line.

  statusline.py                      render from stdin with the theme in the conf file
  statusline.py --theme NAME         render with another theme
  statusline.py --demo normal|warning [--theme NAME]   render sample numbers
  statusline.py --list | --names | --set THEME | --install | --check | --current | --get KEY

Settings live in ~/.config/orbit/claude-statusline.conf (key=value):
  theme=gruvbox      gruvbox, boxed, pills, table or gauge
  currency=$         shown before the cost
  usd_rate=1         Claude reports cost in US dollars; multiply by this

Standard library only. In render mode it never fails: on any error it prints
the model name, so Claude Code always has something to show.
"""
from __future__ import annotations

import argparse
import dataclasses
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import time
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
    cells: int = 10  # bar width; narrowed to fit small terminals


def _get(d: dict, *path):
    for key in path:
        if not isinstance(d, dict):
            return None
        d = d.get(key)
    return d


def _num(x) -> float | None:
    return float(x) if isinstance(x, (int, float)) and not isinstance(x, bool) else None


GIT_CACHE_SECONDS = 5


def git_branch(folder: str) -> tuple[str | None, bool]:
    """Branch and dirty flag. When git is slow (a repo on the Windows drive, /mnt/c),
    the answer is remembered for a few seconds per folder: the status line redraws often."""
    cache = cache_dir() / f"git-{hashlib.sha1(folder.encode()).hexdigest()[:16]}.json"
    try:
        saved = json.loads(cache.read_text())
        if isinstance(saved, dict) and time.time() - float(saved.get("t", 0)) < GIT_CACHE_SECONDS:
            return saved.get("branch"), bool(saved.get("dirty"))
    except (OSError, ValueError, TypeError):
        pass
    started = time.monotonic()
    branch, dirty = _git_branch(folder)
    if time.monotonic() - started >= float(os.environ.get("ORBIT_STATUSLINE_GIT_SLOW") or 0.2):
        save_cache(cache, {"t": time.time(), "branch": branch, "dirty": dirty})
    return branch, dirty


def _git_branch(folder: str) -> tuple[str | None, bool]:
    # --no-optional-locks: never take .git/index.lock, so git commands Claude runs
    # at the same moment can't fail with "index.lock: File exists".
    def run(*args: str) -> str:
        r = subprocess.run(["git", "--no-optional-locks", "-C", folder, *args], capture_output=True, text=True, timeout=1)
        return r.stdout.strip() if r.returncode == 0 else ""

    try:
        branch = run("branch", "--show-current") or run("rev-parse", "--short", "HEAD")
    except (OSError, subprocess.SubprocessError):
        return None, False
    if not branch:
        return None, False
    try:
        return branch, bool(run("status", "--porcelain", "--untracked-files=no"))
    except (OSError, subprocess.SubprocessError):  # slow status (big repo on /mnt/c): keep the branch
        return branch, False


def cache_dir() -> Path:
    base = os.environ.get("XDG_CACHE_HOME") or str(Path.home() / ".cache")
    return Path(base) / "orbit"


def add_usage(usage_by_id: dict, raw: bytes) -> None:
    try:
        msg = json.loads(raw).get("message") or {}
    except (ValueError, AttributeError):
        return
    usage = msg.get("usage") if isinstance(msg, dict) else None
    if not isinstance(usage, dict) or not msg.get("id"):
        return
    tok = lambda k: int(_num(usage.get(k)) or 0)  # noqa: E731
    usage_by_id[str(msg["id"])] = [tok("input_tokens") + tok("cache_creation_input_tokens") + tok("cache_read_input_tokens"),
                                   tok("output_tokens")]


def save_cache(cache: Path, state: dict) -> None:
    try:
        cache.parent.mkdir(parents=True, exist_ok=True)
        tmp = cache.with_name(f"{cache.name}.{os.getpid()}.tmp")
        tmp.write_text(json.dumps(state))
        os.replace(tmp, cache)  # atomic: a cancelled run never leaves half a file
    except OSError:
        pass


def file_head(path: Path) -> str:
    try:
        with path.open("rb") as f:
            return hashlib.sha1(f.read(4096)).hexdigest()
    except OSError:
        return ""


def prune_cache(days: int = 30) -> None:
    """Drop cache files nobody has touched for a month (one per session and folder)."""
    limit = time.time() - days * 86400
    try:
        for f in cache_dir().glob("*.json"):
            if f.stat().st_mtime < limit:
                f.unlink()
    except OSError:
        pass


def transcript_tokens(transcript: str, session: str) -> tuple[int, int] | None:
    """Session totals (in, out) from the transcript. Each reply can appear on several
    lines with the same message id and usage, so each id counts once. Remembers how far
    it read in a cache file, so each refresh reads only the new lines."""
    path = Path(transcript)
    try:
        size = path.stat().st_size
    except OSError:
        return None
    key = "".join(c for c in session if c.isalnum() or c in "-_") or hashlib.sha1(transcript.encode()).hexdigest()[:16]
    cache = cache_dir() / f"statusline-{key}.json"
    head = file_head(path)  # a rewritten transcript starts differently: read it again
    state = {"path": transcript, "head": head, "offset": 0, "usage": {}}
    try:
        saved = json.loads(cache.read_text())
        if (isinstance(saved, dict) and saved.get("path") == transcript and saved.get("head") == head
                and isinstance(saved.get("usage"), dict) and isinstance(saved.get("offset"), int)
                and 0 <= saved["offset"] <= size):
            state = saved
    except (OSError, ValueError):
        pass
    prune_cache()
    # Read in chunks and save after each one: Claude Code cancels a status line that is
    # still running when the next update comes, so a long first read must keep its progress.
    step = int(os.environ.get("ORBIT_STATUSLINE_CHUNK") or 8 * 1024 * 1024)
    with path.open("rb") as f:
        f.seek(state["offset"])
        pending = b""
        while True:
            data = f.read(step)
            if not data:
                break
            pending += data
            end = pending.rfind(b"\n") + 1  # whole lines only; a partial last line waits
            if end == 0:
                continue
            for raw in pending[:end].splitlines():
                add_usage(state["usage"], raw)
            state["offset"] += end
            pending = pending[end:]
            save_cache(cache, state)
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
    elif s.ctx_pct and s.ctx_used:
        # Claude Code measures the percentage against the auto-compact window, which is
        # smaller than the model's; show that window so "18% (36k/200k)" adds up.
        s.ctx_size = round(s.ctx_used * 100 / s.ctx_pct / 1000) * 1000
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
        ctx = fg(FG, "ctx ") + bar(s.ctx_pct, s.cells) + " " + fmt_pct(s.ctx_pct)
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


def vis_len(text: str) -> int:
    return len(re.sub(r"\x1b\[[0-9;]*m", "", text))


DOT = fg(GRAY, " \u00b7 ")


def limit_parts(s: Stats, short: bool = False) -> list[tuple[str, float, str]]:
    """(label, percent, when) for each rate-limit window that has data."""
    parts = []
    if s.five_pct is not None:
        parts.append(("5h", s.five_pct, fmt_left(s.five_reset) if s.five_reset else ""))
    if s.week_pct is not None:
        parts.append(("wk" if short else "week", s.week_pct, fmt_day(s.week_reset) if s.week_reset else ""))
    return parts


def theme_boxed(s: Stats) -> list[str]:
    left = [fg(YELLOW, s.model)] + ([fg(AQUA, s.folder)] if s.folder else []) \
        + ([fg(YELLOW, f"{ICON_BRANCH} {branch_text(s)}")] if s.branch else [])
    head = DOT.join(left)
    cost = fg(ORANGE, fmt_cost(s)) if s.cost is not None else ""
    gauges = []
    if s.ctx_pct is not None:
        gauges.append(fg(FG, "ctx ") + bar(s.ctx_pct, s.cells) + " " + fmt_pct(s.ctx_pct))
    for label, pct, when in limit_parts(s, short=True):
        gauges.append(fg(FG, f"{label} ") + bar(pct, s.cells) + " " + fmt_pct(pct) + (fg(GRAY, f" {when}") if when else ""))
    middle = "   ".join(gauges)
    foot = ""
    if s.tok_in is not None:
        out = s.tok_out or 0
        foot = DOT.join([fg(GREEN, f"in {fmt_tokens(s.tok_in)}"), fg(PURPLE, f"out {fmt_tokens(out)}"),
                         fg(YELLOW, f"total {fmt_tokens(s.tok_in + out)}")])
    width = max(vis_len(head) + vis_len(cost) + 7, vis_len(middle) + 4, vis_len(foot) + 5, 30)
    line = lambda n: fg(GRAY, "\u2500" * max(1, n))  # noqa: E731
    top = fg(GRAY, "\u256d ") + head + " " + line(width - vis_len(head) - vis_len(cost) - 6) \
        + (" " + cost if cost else fg(GRAY, "\u2500")) + fg(GRAY, " \u256e")
    lines = [top]
    if middle:
        lines.append(fg(GRAY, "\u2502 ") + middle + " " * (width - vis_len(middle) - 4) + fg(GRAY, " \u2502"))
    bottom_fill = width - vis_len(foot) - (4 if foot else 3)
    lines.append(fg(GRAY, "\u2570 ") + foot + (" " if foot else "") + line(bottom_fill) + fg(GRAY, "\u256f"))
    return lines


def pill(text: str, colour: str, background: str = PILL_BG) -> str:
    r, g, b = _rgb(background)
    cap = lambda ch: f"\x1b[38;2;{r};{g};{b}m{ch}{RESET}"  # noqa: E731
    return cap("\ue0b6") + bg(background, colour, text) + cap("\ue0b4")


def theme_pills(s: Stats) -> list[str]:
    pills = [pill(s.model, YELLOW)]
    if s.folder:
        pills.append(pill(f"{ICON_FOLDER} {s.folder}", AQUA))
    if s.branch:
        pills.append(pill(f"{ICON_BRANCH} {branch_text(s)}", YELLOW))
    if s.ctx_pct is not None:
        pills.append(pill(f"ctx {s.ctx_pct:.0f}%", DARK, pct_colour(s.ctx_pct)))
    for label, pct, when in limit_parts(s, short=True):
        pills.append(pill(f"{label} {pct:.0f}%" + (f" \u00b7 {when}" if when else ""), DARK, pct_colour(pct)))
    if s.tok_in is not None:
        pills.append(pill(f"\u03a3 {fmt_tokens(s.tok_in + (s.tok_out or 0))}", PURPLE))
    if s.cost is not None:
        pills.append(pill(fmt_cost(s), ORANGE))
    return [" ".join(pills)]


def theme_table(s: Stats) -> list[str]:
    cols: list[tuple[str, str]] = [("MODEL", fg(YELLOW, s.model))]
    if s.folder:
        cols.append(("REPO", fg(AQUA, s.folder)))
    if s.branch:
        cols.append(("BRANCH", fg(YELLOW, branch_text(s))))
    if s.ctx_pct is not None:
        cols.append(("CONTEXT", fmt_pct(s.ctx_pct) + (fg(GRAY, f" {fmt_tokens(s.ctx_used)}") if s.ctx_used is not None else "")))
    if s.tok_in is not None:
        cols.append(("TOKENS IN / OUT", fg(GREEN, fmt_tokens(s.tok_in)) + fg(GRAY, " / ") + fg(PURPLE, fmt_tokens(s.tok_out or 0))))
    if s.cost is not None:
        cols.append(("COST", fg(ORANGE, fmt_cost(s))))
    for label, pct, when in limit_parts(s):
        cols.append(("5-HOUR" if label == "5h" else "WEEKLY", fmt_pct(pct) + (fg(GRAY, f" {when}") if when else "")))
    labels, values = [], []
    for label, value in cols:
        w = max(len(label), vis_len(value)) + 3
        labels.append(fg(GRAY, label.ljust(w)))
        values.append(value + " " * (w - vis_len(value)))
    return ["".join(labels).rstrip(), "".join(values).rstrip()]


def gauge(p: float, cells: int = 10) -> str:
    """Filled cells take the colour of the level they stand for: green, then yellow, then red."""
    filled = max(0, min(cells, round(p / 100 * cells)))
    return "".join(fg(pct_colour((i + 1) * 100 / cells - 1), "\u25b0") for i in range(filled)) \
        + fg(GRAY, "\u25b1" * (cells - filled))


def theme_gauge(s: Stats) -> list[str]:
    top = [fg(YELLOW, s.model)] + ([fg(AQUA, s.folder)] if s.folder else []) \
        + ([fg(YELLOW, f"{ICON_BRANCH} {branch_text(s)}")] if s.branch else [])
    if s.tok_in is not None:
        out = s.tok_out or 0
        top.append(fg(GREEN, f"\u2191{fmt_tokens(s.tok_in)}") + " " + fg(PURPLE, f"\u2193{fmt_tokens(out)}") + " "
                   + fg(YELLOW, f"\u03a3{fmt_tokens(s.tok_in + out)}"))
    if s.cost is not None:
        top.append(fg(ORANGE, fmt_cost(s)))
    gauges = []
    if s.ctx_pct is not None:
        gauges.append(fg(GRAY, "ctx ") + gauge(s.ctx_pct, s.cells) + " " + fmt_pct(s.ctx_pct))
    for label, pct, when in limit_parts(s, short=True):
        gauges.append(fg(GRAY, f"{label} ") + gauge(pct, s.cells) + " " + fmt_pct(pct) + (fg(GRAY, f" {when}") if when else ""))
    return [DOT.join(top)] + (["   ".join(gauges)] if gauges else [])


THEMES: dict[str, Callable[[Stats], list[str]]] = {
    "gruvbox": theme_gruvbox,
    "boxed": theme_boxed,
    "pills": theme_pills,
    "table": theme_table,
    "gauge": theme_gauge,
}


# Least important first. Claude Code cuts lines longer than COLUMNS - 4, which would
# lose the parts at the end (cost, limits), so drop these until the line fits.
NARROW_STEPS: list[Callable[[Stats], None]] = [
    lambda s: setattr(s, "tok_in", None),
    lambda s: setattr(s, "folder", None),
    lambda s: (setattr(s, "ctx_used", None), setattr(s, "ctx_size", None)),
    lambda s: setattr(s, "branch", None),
    lambda s: (setattr(s, "five_reset", None), setattr(s, "week_reset", None)),
    lambda s: setattr(s, "cells", 5),
]


def render(s: Stats, theme: str) -> str:
    draw = THEMES.get(theme, theme_gruvbox)
    lines = draw(s)
    try:
        budget = int(os.environ.get("COLUMNS", "")) - 4
    except ValueError:
        return "\n".join(lines)
    s = dataclasses.replace(s)
    for narrow in NARROW_STEPS:
        if max(map(vis_len, lines)) <= budget:
            break
        narrow(s)
        lines = draw(s)
    return "\n".join(lines)


# ---------- picking and installing ----------------------------------------------------------------------

COMMAND = "python3 ~/orbit/claude/statusline.py"
STATUS_LINE = {"type": "command", "command": COMMAND, "padding": 0}


def settings_path() -> Path:
    return Path.home() / ".claude" / "settings.json"


def load_jsonc(path: Path) -> dict:
    """settings.json may contain comments; reuse the Windows script's JSONC reader."""
    sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "windows"))
    from configure_windows_apps import load_jsonc as _load  # noqa: E402

    return _load(path)


def resolve_theme(value: str) -> str | None:
    if value.isdigit() and 1 <= int(value) <= len(THEME_NAMES):
        return THEME_NAMES[int(value) - 1]
    return value if value in THEMES else None


def list_themes(conf: dict) -> None:
    for i, name in enumerate(THEME_NAMES, 1):
        s = demo_stats("normal")
        s.currency = conf["currency"]
        print(f"  {i}) {name}")
        for line in render(s, name).splitlines():
            print("     " + line)
        print()


def set_theme(value: str) -> int:
    theme = resolve_theme(value)
    if not theme:
        print(f"unknown theme '{value}': pick 1-{len(THEME_NAMES)} or one of {', '.join(THEME_NAMES)}", file=sys.stderr)
        return 2
    path = conf_path()
    try:
        lines = [l for l in path.read_text(encoding="utf-8").splitlines() if l.split("=", 1)[0].strip() != "theme"]
    except OSError:
        lines = []
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text("\n".join([f"theme={theme}"] + lines) + "\n", encoding="utf-8")
    print(f"Claude status line theme: {theme}")
    return 0


def install() -> int:
    path = settings_path()
    try:
        data = load_jsonc(path) if path.exists() else {}
    except ValueError as e:
        where = f" (line {e.lineno}, column {e.colno})" if isinstance(e, json.JSONDecodeError) else ""
        print(f"{path} isn't valid JSON{where}: fix or remove it, then run: orbit claude-theme", file=sys.stderr)
        return 1
    if not isinstance(data, dict):
        print(f"{path} doesn't hold a JSON object: fix or remove it, then run: orbit claude-theme", file=sys.stderr)
        return 1
    if data.get("statusLine") == STATUS_LINE:
        print(f"already set in {path}")
        return 0
    if path.exists():
        backup = path.with_name(f"{path.name}.bak.{datetime.now():%Y%m%d%H%M%S}")
        shutil.copy2(path, backup)
        print(f"backup: {backup}")
    data["statusLine"] = STATUS_LINE
    path.parent.mkdir(parents=True, exist_ok=True)
    text = path.read_text(encoding="utf-8") if path.exists() else ""
    edited = set_key_in_text(text, "statusLine", STATUS_LINE) if text.strip() else None
    if edited is not None and parse_jsonc_text(edited) == data:
        path.write_text(edited, encoding="utf-8")   # comments and layout kept
    else:
        path.write_text(json.dumps(data, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
        if text.strip():
            print("note: settings.json was rewritten without its comments; the backup above has them")
    print(f"status line set in {path}")
    return 0


def parse_jsonc_text(text: str):
    sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "windows"))
    from configure_windows_apps import strip_jsonc  # noqa: E402

    try:
        return json.loads(strip_jsonc(text))
    except ValueError:
        return None


def _tokens(text: str):
    """(kind, start, end, value) for JSON-with-comments text; comments are skipped."""
    i, n = 0, len(text)
    while i < n:
        c = text[i]
        if c == '"':
            j = i + 1
            while j < n and text[j] != '"':
                j += 2 if text[j] == "\\" else 1
            yield "str", i, j + 1, text[i + 1:j]
            i = j + 1
        elif text.startswith("//", i):
            j = text.find("\n", i)
            i = n if j < 0 else j
        elif text.startswith("/*", i):
            j = text.find("*/", i + 2)
            i = n if j < 0 else j + 2
        elif c in "{}[],:":
            yield "p", i, i + 1, c
            i += 1
        elif c.isspace():
            i += 1
        else:
            j = i
            while j < n and not text[j].isspace() and text[j] not in '{}[],:"' and not text.startswith(("//", "/*"), j):
                j += 1
            yield "lit", i, j, text[i:j]
            i = j


def set_key_in_text(text: str, key: str, value) -> str | None:
    """Set a top-level key by editing the text, so comments and layout survive.
    Returns None when the text isn't a JSON object it can edit."""
    toks = list(_tokens(text))
    if not toks or toks[0][3] != "{":
        return None
    depth, root_end, span, members = 0, None, None, False
    k = 0
    while k < len(toks):
        kind, start, end, val = toks[k]
        if kind == "p" and val in "{[":
            depth += 1
        elif kind == "p" and val in "}]":
            depth -= 1
            if depth == 0:
                root_end = start
                break
        elif depth == 1:
            members = True
            if kind == "str" and k + 2 < len(toks) and toks[k + 1][3] == ":" and val == key:
                v = k + 2
                if toks[v][3] in ("{", "["):   # find the matching close
                    d, w = 0, v
                    while w < len(toks):
                        if toks[w][0] == "p" and toks[w][3] in "{[":
                            d += 1
                        elif toks[w][0] == "p" and toks[w][3] in "}]":
                            d -= 1
                            if d == 0:
                                break
                        w += 1
                    span = (toks[v][1], toks[w][2])
                    k = w
                else:
                    span = (toks[v][1], toks[v][2])
                    k = v
        k += 1
    if root_end is None:
        return None
    dumped = json.dumps(value, ensure_ascii=False)
    if span:
        return text[:span[0]] + dumped + text[span[1]:]
    before = text[:root_end].rstrip(" \t")
    sep = ",\n" if members else "\n"
    return before + f"{sep}  {json.dumps(key)}: {dumped}\n" + text[root_end:]


def check() -> int:
    try:
        return 0 if load_jsonc(settings_path()).get("statusLine", {}).get("command") == COMMAND else 1
    except (OSError, ValueError, AttributeError):
        return 1


# ---------- command line ------------------------------------------------------------------------------


def main(argv: list[str]) -> int:
    ap = argparse.ArgumentParser(description="orbit's Claude Code status line")
    ap.add_argument("--theme", help="theme to use instead of the one in the conf file")
    ap.add_argument("--demo", choices=["normal", "warning"], help="render sample numbers")
    ap.add_argument("--list", action="store_true", help="show every theme with sample numbers")
    ap.add_argument("--set", metavar="THEME", help="save the theme to use (name or 1-5)")
    ap.add_argument("--install", action="store_true", help="make this script Claude Code's status line")
    ap.add_argument("--check", action="store_true", help="exit 0 if Claude Code uses this status line")
    ap.add_argument("--get", metavar="KEY", help="print a setting from the conf file (theme, currency, usd_rate)")
    ap.add_argument("--current", action="store_true", help="print the theme in use")
    ap.add_argument("--names", action="store_true", help="print the theme names, one per line")
    args = ap.parse_args(argv)
    conf = load_conf(conf_path())
    if args.current:
        args.get = "theme"
    if args.get:
        print(conf.get(args.get, ""))
        return 0 if args.get in conf else 2
    if args.names:
        print("\n".join(THEME_NAMES))
        return 0
    if args.list:
        list_themes(conf)
        return 0
    if args.set:
        return set_theme(args.set)
    if args.install:
        return install()
    if args.check:
        return check()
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
