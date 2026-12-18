#!/usr/bin/env python3
"""Point Windows Terminal and VS Code at the Nerd Font (and add a Gruvbox scheme).

Run from WSL by install.sh. Edits:
  * Windows Terminal settings.json  -> profiles.defaults.font.face (+ Gruvbox Dark scheme)
  * VS Code user settings.json      -> terminal.integrated.fontFamily

Both files are JSON-with-comments. A timestamped .bak copy is written before any change;
comments in the original are not preserved in the rewritten file (the backup keeps them).
"""
import argparse
import json
import shutil
import sys
import time
from pathlib import Path

GRUVBOX_DARK = {
    "name": "Gruvbox Dark",
    "background": "#282828",
    "foreground": "#EBDBB2",
    "cursorColor": "#EBDBB2",
    "selectionBackground": "#665C54",
    "black": "#282828",
    "red": "#CC241D",
    "green": "#98971A",
    "yellow": "#D79921",
    "blue": "#458588",
    "purple": "#B16286",
    "cyan": "#689D6A",
    "white": "#A89984",
    "brightBlack": "#928374",
    "brightRed": "#FB4934",
    "brightGreen": "#B8BB26",
    "brightYellow": "#FABD2F",
    "brightBlue": "#83A598",
    "brightPurple": "#D3869B",
    "brightCyan": "#8EC07C",
    "brightWhite": "#EBDBB2",
}


def strip_jsonc(text: str) -> str:
    """Remove // and /* */ comments and trailing commas, leaving strings untouched."""
    out, i, n = [], 0, len(text)
    in_str = False
    while i < n:
        ch = text[i]
        if in_str:
            out.append(ch)
            if ch == "\\" and i + 1 < n:
                out.append(text[i + 1])
                i += 2
                continue
            if ch == '"':
                in_str = False
            i += 1
            continue
        if ch == '"':
            in_str = True
            out.append(ch)
            i += 1
        elif text.startswith("//", i):
            while i < n and text[i] not in "\r\n":
                i += 1
        elif text.startswith("/*", i):
            end = text.find("*/", i + 2)
            i = n if end == -1 else end + 2
        else:
            out.append(ch)
            i += 1
    cleaned = "".join(out)

    # Drop trailing commas before } or ] (outside strings).
    out, in_str, i, n = [], False, 0, len(cleaned)
    while i < n:
        ch = cleaned[i]
        if in_str:
            out.append(ch)
            if ch == "\\" and i + 1 < n:
                out.append(cleaned[i + 1])
                i += 2
                continue
            if ch == '"':
                in_str = False
        elif ch == '"':
            in_str = True
            out.append(ch)
        elif ch == ",":
            j = i + 1
            while j < n and cleaned[j] in " \t\r\n":
                j += 1
            if j < n and cleaned[j] in "}]":
                i += 1
                continue
            out.append(ch)
        else:
            out.append(ch)
        i += 1
    return "".join(out)


def load_jsonc(path: Path) -> dict:
    raw = path.read_text(encoding="utf-8-sig")
    if not raw.strip():
        return {}
    return json.loads(strip_jsonc(raw))


def save_with_backup(path: Path, data: dict, original_exists: bool) -> None:
    if original_exists:
        backup = path.with_name(f"{path.name}.bak.{time.strftime('%Y%m%d%H%M%S')}")
        shutil.copy2(path, backup)
        print(f"    backup: {backup}")
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(data, indent=4, ensure_ascii=False) + "\n", encoding="utf-8")


def configure_windows_terminal(localappdata: Path, font: str, theme: bool) -> bool:
    candidates = [
        localappdata / "Packages/Microsoft.WindowsTerminal_8wekyb3d8bbwe/LocalState/settings.json",
        localappdata / "Packages/Microsoft.WindowsTerminalPreview_8wekyb3d8bbwe/LocalState/settings.json",
        localappdata / "Microsoft/Windows Terminal/settings.json",
    ]
    found = [p for p in candidates if p.exists()]
    if not found:
        print("    ! Windows Terminal settings not found (open Windows Terminal once, then re-run)")
        return True
    ok = True
    for path in found:
        try:
            data = load_jsonc(path)
        except json.JSONDecodeError as exc:
            print(f"    ✗ could not parse {path}: {exc}")
            ok = False
            continue
        before = json.dumps(data, sort_keys=True)

        profiles = data.setdefault("profiles", {})
        if isinstance(profiles, list):  # very old format: list of profiles
            profiles = data["profiles"] = {"defaults": {}, "list": profiles}
        defaults = profiles.setdefault("defaults", {})
        defaults.pop("fontFace", None)  # legacy key, superseded by font.face
        defaults.setdefault("font", {})["face"] = font

        if theme:
            schemes = data.setdefault("schemes", [])
            schemes[:] = [s for s in schemes if s.get("name") != GRUVBOX_DARK["name"]]
            schemes.append(GRUVBOX_DARK)
            defaults["colorScheme"] = GRUVBOX_DARK["name"]

        if json.dumps(data, sort_keys=True) == before:
            print(f"    ✓ Windows Terminal already set: {path.parent.parent.name}")
            continue
        save_with_backup(path, data, original_exists=True)
        print(f"    ✓ Windows Terminal font -> {font}" + (" + Gruvbox Dark" if theme else ""))
    return ok


def configure_vscode(appdata: Path, font: str) -> bool:
    path = appdata / "Code/User/settings.json"
    exists = path.exists()
    try:
        data = load_jsonc(path) if exists else {}
    except json.JSONDecodeError as exc:
        print(f"    ✗ could not parse {path}: {exc}")
        return False
    want = f"'{font}', monospace"
    if data.get("terminal.integrated.fontFamily") == want:
        print("    ✓ VS Code terminal font already set")
        return True
    data["terminal.integrated.fontFamily"] = want
    save_with_backup(path, data, original_exists=exists)
    print(f"    ✓ VS Code terminal font -> {font}")
    return True


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--font", required=True)
    ap.add_argument("--localappdata", required=True, type=Path)
    ap.add_argument("--appdata", required=True, type=Path)
    ap.add_argument("--no-theme", action="store_true")
    args = ap.parse_args()
    ok = configure_windows_terminal(args.localappdata, args.font, theme=not args.no_theme)
    ok = configure_vscode(args.appdata, args.font) and ok
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
