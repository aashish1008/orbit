#!/usr/bin/env bash
# shellcheck disable=SC2016  # many tests pass code to bash -c / zsh -c in single quotes on purpose
# ------------------------------------------------------------------------------
# orbit tests: run locally (bash tests/run_tests.sh) and in GitHub Actions.
# Everything runs in throwaway HOME folders; your real config is never touched.
# Needs: bash, zsh, git, python3, shellcheck, ssh-keygen; oh-my-posh is optional
# locally (its checks are skipped when it's missing) and required in CI.
# ------------------------------------------------------------------------------
set -uo pipefail
# CI runners set these to their own folders; every test uses a temp HOME instead.
unset XDG_CONFIG_HOME XDG_CACHE_HOME

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO" || exit 1
PASS=0; FAIL=0; SKIPPED=0
pass() { PASS=$((PASS + 1)); printf '  ✓ %s\n' "$1"; }
fail() { FAIL=$((FAIL + 1)); printf '  ✗ %s\n' "$1"; [[ -n "${2:-}" ]] && printf '%s\n' "$2" | sed 's/^/      /'; }
skip() { SKIPPED=$((SKIPPED + 1)); printf '  – %s (skipped: %s)\n' "$1" "$2"; }
section() { printf '\n%s\n' "$*"; }
# check "<name>" <command…>: pass when the command succeeds, show its output when it fails.
check() { local name="$1" out; shift; if out="$("$@" 2>&1)"; then pass "$name"; else fail "$name" "$out"; fi; }
# expect_has "<name>" "<text it must contain>" "<output>"
expect_has() { if [[ "$3" == *"$2"* ]]; then pass "$1"; else fail "$1" "$3"; fi; }
# expect_fails "<name>" <command…>: pass when the command fails
expect_fails() { local name="$1"; shift; if "$@" >/dev/null 2>&1; then fail "$name" "it succeeded"; else pass "$name"; fi; }
# expect_eq "<name>" "<expected>" "<actual>"
expect_eq() { if [[ "$2" == "$3" ]]; then pass "$1"; else fail "$1" "expected: $2"$'\n'"got:      $3"; fi; }

# A throwaway HOME with two accounts: personal (default, github.com) and work
# (github.com via alias github-work, main folder ~/work).
new_home() {
  local h; h="$(mktemp -d)"
  mkdir -p "$h/work" "$h/.config/git/accounts.d" "$h/.ssh"
  ln -s "$REPO" "$h/orbit"
  printf 'personal|Pat Dev|pat@personal.test|github.com|github.com||%s/.ssh/id_p|u\n' "$h" >"$h/.config/git/accounts"
  printf 'work|Pat Dev|pat@work.test|github.com|github-work|%s/work|%s/.ssh/id_w|u\n' "$h" "$h" >>"$h/.config/git/accounts"
  printf '[user]\n  name = Pat Dev\n  email = pat@work.test\n' >"$h/.config/git/accounts.d/work.gitconfig"
  HOME="$h" git config --global user.name "Pat Dev"
  HOME="$h" git config --global user.email pat@personal.test
  printf '%s' "$h"
}
acct() { HOME="$H" bash "$REPO/bin/orbit-account" "$@"; }
email_in() { git init -q "$1" 2>/dev/null; HOME="$H" git -C "$1" config user.email; }

# ---------------------------------------------------------------------------------
section "Lint and syntax"
check "shellcheck -S warning install.sh" shellcheck -S warning install.sh
check "shellcheck bin/* tests/*.sh" shellcheck bin/orbit-account bin/orbit-doctor tests/run_tests.sh
check "bash -n install.sh" bash -n install.sh
check "zsh -n zsh/zshrc" zsh -n zsh/zshrc
check "configure_windows_apps.py compiles" python3 -c 'import ast,sys; ast.parse(open(sys.argv[1]).read())' windows/configure_windows_apps.py
check "theme is valid JSON" python3 -m json.tool posh/orbit.omp.json
check "no Windows line endings in Linux files" bash -c '! grep -lI $'"'"'\r'"'"' install.sh zsh/zshrc bin/* posh/*.json claude/*.txt tests/*.sh windows/*.py'

section "Skills catalog"
check "every line has category|pack|skill|description, and the pack exists" python3 - <<'EOF'
import re, sys
packs = set(re.search(r"SKILL_PACK_KEYS=\(([^)]*)\)", open("install.sh").read()).group(1).split())
bad = []
for n, line in enumerate(open("claude/skills_catalog.txt"), 1):
    line = line.rstrip("\n")
    if not line or line.startswith("#"):
        continue
    parts = line.split("|")
    if len(parts) != 4 or not all(parts) or parts[1] not in packs:
        bad.append(f"line {n}: {line}")
if bad:
    sys.exit("\n".join(bad))
EOF

section "Prompt theme"
if command -v oh-my-posh >/dev/null; then
  export XDG_CACHE_HOME; XDG_CACHE_HOME="$(mktemp -d)"
  check "oh-my-posh renders the primary prompt" oh-my-posh print primary --config posh/orbit.omp.json --shell zsh --terminal-width 120
  out="$(ORBIT_GIT_ACCOUNT="Pat Dev (work)" oh-my-posh print primary --config posh/orbit.omp.json --shell zsh --terminal-width 160 --pwd "$REPO" 2>&1)"
  expect_has "git account appears in the prompt" "Pat Dev (work)" "$out"
  out="$(oh-my-posh print right --config posh/orbit.omp.json --shell zsh 2>&1)"
  if [[ "$out" =~ [0-9]{2}/[0-9]{2}/[0-9]{4} ]]; then pass "date (DD/MM/YYYY) on the right"; else fail "date (DD/MM/YYYY) on the right" "$out"; fi
  out="$(oh-my-posh config export --config posh/orbit.omp.json --format json 2>&1)"
  for key in native_fallback branch_template time_format; do
    expect_has "option '$key' survives config export" "\"$key\"" "$out"
  done
else
  skip "prompt theme checks" "oh-my-posh not installed"
fi

section "orbit account"
H="$(new_home)"
mkdir -p "$H/Office Stuff/side" "$H/elsewhere"
acct --restore <<<"$H/work|work" >/dev/null
expect_eq "main folder uses work" "pat@work.test" "$(email_in "$H/work/r1")"
expect_eq "other folders use the default account" "pat@personal.test" "$(email_in "$H/elsewhere/r2")"
acct personal "$H/Office Stuff/side" >/dev/null       # deeper rule first…
acct work "$H/Office Stuff" >/dev/null                # …then the wider one
expect_eq "folder with a space uses work" "pat@work.test" "$(email_in "$H/Office Stuff/r3")"
expect_eq "nested personal folder wins over the wider work folder" "pat@personal.test" "$(email_in "$H/Office Stuff/side/r4")"
expect_eq "--label gives the deepest rule" "personal" "$(cd "$H/Office Stuff/side" && acct --label)"
acct personal "$H/Office Stuff" >/dev/null
expect_eq "re-pointing a rule" "pat@personal.test" "$(email_in "$H/Office Stuff/r3")"
acct --remove "$H/Office Stuff" >/dev/null
expect_eq "removing a rule falls back to the default" "personal" "$(cd "$H/Office Stuff" && acct --label)"
mkdir -p "$H/gone"; acct work "$H/gone" >/dev/null; rmdir "$H/gone"
acct --remove "$H/gone" >/dev/null
expect_eq "a rule for a deleted folder can be removed" "" "$(acct --dump | grep -F "$H/gone|" || true)"
sections="$(grep -c '^\[includeIf ' "$H/.gitconfig")"; keys="$(HOME="$H" git config --global --get-regexp '^includeif' | wc -l)"
expect_eq "no empty includeIf sections left behind" "$keys" "$sections"
expect_fails "unknown label is rejected" acct wrok
expect_fails "missing folder is rejected" acct work /no/such/folder
order="$(grep -o 'gitdir:[^"]*' "$H/.gitconfig" | awk -F/ '{print NF}' | paste -sd' ')"
expect_eq "rules are sorted widest first" "$(tr ' ' '\n' <<<"$order" | sort -n | paste -sd' ')" "$order"

section "gclone"
H="$(new_home)"; mkdir -p "$H/Office Stuff"; acct --restore <<<"$H/work|work" >/dev/null; acct work "$H/Office Stuff" >/dev/null
cp zsh/zshrc "$H/.zshrc"
gc() { HOME="$H" zsh -ic 'git() { [[ $1 == clone ]] && print -r -- "$2" || command git "$@"; }; cd "$1" && gclone "$2"' _ "$1" "$2" 2>/dev/null | tail -1; }
expect_eq "gclone in ~/work uses the work alias" "git@github-work:acme/app.git" "$(gc "$H/work" git@github.com:acme/app.git)"
expect_eq "gclone in an orbit account folder uses the work alias" "git@github-work:acme/app.git" "$(gc "$H/Office Stuff" https://github.com/acme/app.git)"
expect_eq "gclone elsewhere leaves the URL alone" "git@github.com:acme/app.git" "$(gc "$H" git@github.com:acme/app.git)"

section "orbit command (zsh)"
out="$(HOME="$H" zsh -ic 'orbit --help' 2>&1)"
for w in --reload account doctor claude-theme; do expect_has "orbit --help lists $w" "$w" "$out"; done
expect_fails "unknown orbit option fails" env HOME="$H" zsh -ic 'orbit --nope'
out="$(HOME="$H" zsh -fic "alias orbit='cd ~/orbit'; source \$HOME/.zshrc; whence -w orbit" 2>&1)"
expect_has "re-sourcing replaces the old orbit alias" "orbit: function" "$out"

section "orbit doctor"
H="$(new_home)"
ssh-keygen -q -t ed25519 -N "" -f "$H/.ssh/id_p"; chmod 644 "$H/.ssh/id_p"     # unsafe permissions
out="$(cd "$H" && HOME="$H" bash "$REPO/bin/orbit-doctor" --offline 2>&1)"; rc=$?
expect_eq "doctor exits 1 when something is broken" "1" "$rc"
expect_has "doctor flags an unsafe key" "readable by others (644)" "$out"
expect_has "doctor flags a missing key" "SSH key missing" "$out"
expect_has "doctor flags a missing ~/.zshrc link" ".zshrc is not linked to orbit" "$out"

section "Installer: git accounts (scripted answers, no network)"
H="$(mktemp -d)"; mkdir -p "$H/Office Stuff"
STUB="$(mktemp -d)"
printf '#!/bin/sh\necho "Permission denied (publickey)." >&2; exit 255\n' >"$STUB/ssh"
printf '#!/bin/sh\nexit 0\n' >"$STUB/ssh-keyscan"; chmod +x "$STUB/ssh" "$STUB/ssh-keyscan"
ANS="$(mktemp)"
printf '%s\n' 2 n "" "" "Pat Dev" pat@personal.test "" 3 "" pat@work.test "" "\"$H/Office Stuff\"" "" "" n "" n >"$ANS"
out="$(HOME="$H" PATH="$STUB:/usr/bin:/bin" TTY_IN="$ANS" INSTALL_SH_NO_MAIN=1 ORBIT_DIR="$REPO" \
  bash -c 'source ./install.sh; setup_git_accounts' 2>&1)"; rc=$?
expect_eq "setup_git_accounts succeeds" "0" "$rc"
expect_eq "extra folder from the question uses work" "pat@work.test" "$(email_in "$H/Office Stuff/r1")"
expect_eq "main folder uses work" "pat@work.test" "$(email_in "$H/work/r2")"
mkdir -p "$H/Office Stuff/mine"; HOME="$H" bash bin/orbit-account personal "$H/Office Stuff/mine" >/dev/null
printf '%s\n' y 2 n "" "" "" pat@personal.test "" 3 "" pat@work.test "" "" "" n "" n >"$ANS"
HOME="$H" PATH="$STUB:/usr/bin:/bin" TTY_IN="$ANS" INSTALL_SH_NO_MAIN=1 ORBIT_DIR="$REPO" \
  bash -c 'source ./install.sh; setup_git_accounts' >/dev/null 2>&1
expect_eq "re-running setup keeps orbit account rules" "pat@personal.test" "$(email_in "$H/Office Stuff/mine/r3")"
expect_eq "re-running setup keeps extra folders" "pat@work.test" "$(email_in "$H/Office Stuff/r4")"

section "Claude status line"
SLH="$(mktemp -d)"; mkdir -p "$SLH/.config/orbit" "$SLH/feat-x-repo" "$SLH/plain"
git -C "$SLH/feat-x-repo" init -q -b feat-x
git -C "$SLH/feat-x-repo" -c user.name=T -c user.email=t@t.test commit -q --allow-empty -m init
NOW="$(date +%s)"
sl_input() {  # sl_input <dir> <transcript>: the fixture with placeholders filled in
  sed -e "s|__DIR__|$1|g" -e "s|__TRANSCRIPT__|$2|" -e "s|__FIVE_RESET__|$((NOW + 8010))|" \
      -e "s|__WEEK_RESET__|$((NOW + 300000))|" tests/fixtures/statusline_input.json
}
plain() { sed -e $'s/\e\\[[0-9;]*m//g'; }
sl() { HOME="$SLH" XDG_CONFIG_HOME="$SLH/.config" python3 claude/statusline.py "$@"; }
TR="$REPO/tests/fixtures/statusline_transcript.jsonl"
out="$(sl_input "$SLH/feat-x-repo" "$TR" | sl 2>&1 | plain)"
expect_has "status line shows the model" "Opus 5.5" "$out"
expect_has "status line shows the folder" "feat-x-repo" "$out"
expect_has "status line shows the branch" "feat-x" "$out"
expect_has "status line shows the context" "18% (36k/200k)" "$out"
expect_has "transcript totals count each message once (in)" "in 2.0k" "$out"
expect_has "transcript totals count each message once (out)" "out 250" "$out"
expect_has "status line shows the cost" "\$3.42" "$out"
expect_has "status line shows the 5-hour limit" "5h 23%" "$out"
expect_has "status line shows time to the 5-hour reset" "2h13m" "$out"
expect_has "status line shows the weekly limit" "week 41%" "$out"
touch "$SLH/feat-x-repo/new.txt"; git -C "$SLH/feat-x-repo" add new.txt
out="$(sl_input "$SLH/feat-x-repo" "$TR" | sl 2>&1 | plain)"
expect_has "status line marks a dirty branch" "feat-x*" "$out"
printf 'currency=S$\nusd_rate=1.35\n' >"$SLH/.config/orbit/claude-statusline.conf"
out="$(sl_input "$SLH/feat-x-repo" "$TR" | sl 2>&1 | plain)"
expect_has "status line converts the cost with the conf rate" "S\$4.62" "$out"
rm "$SLH/.config/orbit/claude-statusline.conf"
out="$(printf '{"model":{"display_name":"Opus 5.5"}}' | sl 2>&1 | plain)"; rc=$?
expect_eq "minimal input exits 0" "0" "$rc"
expect_has "minimal input still shows the model" "Opus 5.5" "$out"
expect_fails "minimal input prints no None" grep -q None <<<"$out"
out="$(sl_input "$SLH/feat-x-repo" "$TR" | python3 -c 'import json,sys; d=json.load(sys.stdin); d.pop("rate_limits"); print(json.dumps(d))' | sl 2>&1 | plain)"
expect_fails "no rate_limits hides the 5-hour part" grep -q '5h' <<<"$out"
expect_fails "no rate_limits hides the weekly part" grep -q 'week' <<<"$out"
out="$(sl_input "$SLH/feat-x-repo" "$SLH/missing.jsonl" | sl 2>&1 | plain)"
expect_fails "missing transcript hides token totals" grep -q 'in [0-9]' <<<"$out"
out="$(sl_input "$SLH/plain" "$TR" | sl 2>&1 | plain)"
expect_fails "folder without git shows no branch" grep -q $'\ue725' <<<"$out"
out="$(printf 'not json' | sl 2>&1)"; rc=$?
expect_eq "garbage input exits 0" "0" "$rc"
expect_eq "garbage input prints Claude" "Claude" "$out"
out="$(sl --demo warning 2>&1)"
expect_has "demo warning shows 91% in red" $'\e[38;2;251;73;52m91%' "$out"

for t in boxed pills table gauge; do
  out="$(sl --theme "$t" --demo normal 2>&1 | plain)"; rc=$?
  expect_eq "theme $t exits 0" "0" "$rc"
  expect_has "theme $t shows the model" "Opus 5.5" "$out"
  expect_has "theme $t shows the cost" "\$3.42" "$out"
done
out="$(sl --theme boxed --demo normal | plain)"
expect_eq "boxed theme draws a three-line card" "╭ │ ╰" "$(python3 -c 'import sys; print(" ".join(l[:1] for l in sys.stdin.read().splitlines()))' <<<"$out")"
widths() { python3 -c 'import sys; print(" ".join(str(len(l)) for l in sys.stdin.read().splitlines()))'; }
w="$(sl --theme boxed --demo normal | plain | widths)"
expect_eq "boxed card lines are the same width" "${w%% *} ${w%% *} ${w%% *}" "$w"
w="$(printf '{"model":{"display_name":"Opus 5.5"},"cost":{"total_cost_usd":1}}' | sl --theme boxed | plain | widths)"
expect_eq "boxed card with little data keeps its width" "${w%% *} ${w%% *}" "$w"
out="$(sl --theme table --demo normal | plain)"
expect_eq "table theme has a label row and a value row" "2 MODEL" "$(wc -l <<<"$out" | tr -d ' ') $(head -1 <<<"$out" | awk '{print $1}')"
expect_has "table theme labels the context column" "CONTEXT" "$(head -1 <<<"$out")"
out="$(sl_input "$SLH/feat-x-repo" "$TR" | python3 -c 'import json,sys; d=json.load(sys.stdin); d.pop("rate_limits"); print(json.dumps(d))' | sl --theme table | plain)"
expect_has "table theme without limits still has its columns" "MODEL" "$out"
expect_fails "table theme drops the 5-hour column without limits" grep -q '5-HOUR' <<<"$out"
expect_has "gauge theme turns red when nearly full" $'\e[38;2;251;73;52m\u25b0' "$(sl --theme gauge --demo warning | sed -n 2p)"
out="$(sl --theme nope --demo normal 2>&1 | plain)"; rc=$?
expect_eq "unknown theme exits 0" "0" "$rc"
expect_has "unknown theme falls back to gruvbox" "week 41%" "$out"

section "Claude status line: pick and install"
SLH="$(mktemp -d)"; mkdir -p "$SLH/.config/orbit" "$SLH/.claude"
printf 'currency=S$\n' >"$SLH/.config/orbit/claude-statusline.conf"
out="$(sl --list | plain)"
expect_has "--list numbers the first theme" "1) gruvbox" "$out"
expect_has "--list numbers the last theme" "5) gauge" "$out"
expect_has "--list shows a preview" "Opus 5.5" "$out"
sl --set 3 >/dev/null
expect_has "--set by number saves the theme" "theme=pills" "$(cat "$SLH/.config/orbit/claude-statusline.conf")"
expect_has "--set keeps other settings" "currency=S\$" "$(cat "$SLH/.config/orbit/claude-statusline.conf")"
sl --set table >/dev/null
expect_has "--set by name saves the theme" "theme=table" "$(cat "$SLH/.config/orbit/claude-statusline.conf")"
sl --set nope >/dev/null 2>&1; rc=$?
expect_eq "--set rejects an unknown theme" "2" "$rc"
sl --check >/dev/null 2>&1; rc=$?
expect_eq "--check fails before install" "1" "$rc"
printf '{\n  // my settings\n  "model": "opus",\n  "statusLine": {"type": "command", "command": "other"}\n}\n' >"$SLH/.claude/settings.json"
sl --install >/dev/null
settings="$(python3 -c 'import sys; sys.path.insert(0,"windows"); from configure_windows_apps import load_jsonc; from pathlib import Path
d=load_jsonc(Path(sys.argv[1])); print(d["model"], d["statusLine"]["command"])' "$SLH/.claude/settings.json" 2>&1)"
expect_eq "--install sets orbit's command and keeps other settings" "opus python3 ~/orbit/claude/statusline.py" "$settings"
expect_eq "--install backs up settings.json first" "1" "$(find "$SLH/.claude" -name 'settings.json.bak.*' | wc -l | tr -d ' ')"
out="$(sl --install)"
expect_has "--install again says it's already set" "already set" "$out"
expect_eq "--install again makes no new backup" "1" "$(find "$SLH/.claude" -name 'settings.json.bak.*' | wc -l | tr -d ' ')"
check "--check passes after install" sl --check
SLH="$(mktemp -d)"; sl --install >/dev/null
check "--install creates settings.json when missing" test -f "$SLH/.claude/settings.json"

section "Claude status line: installer, orbit claude-theme, doctor"
CSTUB="$(mktemp -d)"; printf '#!/bin/sh\nexit 0\n' >"$CSTUB/claude"; chmod +x "$CSTUB/claude"
H="$(new_home)"; cp zsh/zshrc "$H/.zshrc"
inst() {  # inst <env assignments…>: choose_claude_theme + install_claude_statusline in $H
  env HOME="$H" XDG_CONFIG_HOME="$H/.config" PATH="$CSTUB:$PATH" INSTALL_SH_NO_MAIN=1 ORBIT_DIR="$REPO" "$@" \
    bash -c 'source ./install.sh; choose_claude_theme; install_claude_statusline'
}
conf_theme() { grep '^theme=' "$H/.config/orbit/claude-statusline.conf" 2>/dev/null; }
inst CLAUDE_THEME=gauge >/dev/null 2>&1; rc=$?
expect_eq "installer step succeeds" "0" "$rc"
expect_eq "CLAUDE_THEME picks the theme" "theme=gauge" "$(conf_theme)"
check "installer sets the status line in Claude Code" env HOME="$H" python3 claude/statusline.py --check
printf '%s\n' 9 2 >"$ANS"
out="$(inst TTY_IN="$ANS" 2>&1)"
expect_eq "menu answer picks the theme (after a wrong number)" "theme=boxed" "$(conf_theme)"
expect_has "menu shows the previews" "5) gauge" "$(plain <<<"$out")"
expect_has "menu rejects a number out of range" "isn't one of 1-5" "$(plain <<<"$out")"
inst YES=1 >/dev/null 2>&1
expect_eq "unattended re-run keeps the chosen theme" "theme=boxed" "$(conf_theme)"
H2="$(new_home)"; env HOME="$H2" XDG_CONFIG_HOME="$H2/.config" PATH="$CSTUB:$PATH" INSTALL_SH_NO_MAIN=1 ORBIT_DIR="$REPO" YES=1 \
  bash -c 'source ./install.sh; choose_claude_theme; install_claude_statusline' >/dev/null 2>&1
expect_eq "unattended first install uses gruvbox" "theme=gruvbox" "$(grep '^theme=' "$H2/.config/orbit/claude-statusline.conf")"
out="$(env HOME="$H" PATH="/usr/bin:/bin" INSTALL_SH_NO_MAIN=1 ORBIT_DIR="$REPO" CLAUDE_THEME=1 \
  bash -c 'source ./install.sh; choose_claude_theme; install_claude_statusline' 2>&1)"; rc=$?
expect_eq "installer step fails without Claude Code" "1" "$rc"
expect_has "and says what to pick" "pick" "$(plain <<<"$out")"
env HOME="$H" XDG_CONFIG_HOME="$H/.config" zsh -ic 'orbit claude-theme 4' >/dev/null 2>&1
expect_eq "orbit claude-theme N switches the theme" "theme=table" "$(conf_theme)"
printf '%s\n' x 3 >"$ANS"
env HOME="$H" XDG_CONFIG_HOME="$H/.config" zsh -ic 'orbit claude-theme' <"$ANS" >/dev/null 2>&1
expect_eq "orbit claude-theme asks and switches" "theme=pills" "$(conf_theme)"
printf '%s\n' q >"$ANS"
out="$(env HOME="$H" XDG_CONFIG_HOME="$H/.config" zsh -ic 'orbit claude-theme' <"$ANS" 2>&1)"
expect_has "orbit claude-theme: q cancels" "Cancelled" "$out"
expect_eq "orbit claude-theme: cancelling changes nothing" "theme=pills" "$(conf_theme)"
H3="$(new_home)"
out="$(cd "$H3" && HOME="$H3" PATH="$CSTUB:$PATH" bash "$REPO/bin/orbit-doctor" --offline 2>&1 | plain)"
expect_has "doctor: status line not set up is optional" "Claude status line not set up (optional" "$out"
expect_fails "doctor: no warning when the status line was never set up" grep -q "status line isn't orbit's" <<<"$out"
mkdir -p "$H3/.config/orbit"; echo 'theme=gauge' >"$H3/.config/orbit/claude-statusline.conf"
out="$(cd "$H3" && HOME="$H3" PATH="$CSTUB:$PATH" bash "$REPO/bin/orbit-doctor" --offline 2>&1 | plain)"
expect_has "doctor warns when orbit's status line was replaced" "Claude status line isn't orbit's" "$out"
expect_has "doctor gives the fix" "orbit claude-theme" "$out"
out="$(cd "$H" && HOME="$H" XDG_CONFIG_HOME="$H/.config" PATH="$CSTUB:$PATH" bash "$REPO/bin/orbit-doctor" --offline 2>&1 | plain)"
expect_has "doctor shows the theme in use" "Claude status line: pills" "$out"

section "Claude status line: review fixes"
SLH="$(mktemp -d)"; mkdir -p "$SLH/repo" "$SLH/.claude" "$SLH/bin"
git -C "$SLH/repo" init -q -b main; git -C "$SLH/repo" -c user.name=T -c user.email=t@t.test commit -q --allow-empty -m init
REALGIT="$(command -v git)"
printf '#!/bin/sh\necho "$*" >>"%s/git.log"\ncase "$*" in *status*) [ -n "$SLOW_STATUS" ] && sleep 3;; esac\nexec "%s" "$@"\n' "$SLH" "$REALGIT" >"$SLH/bin/git"
chmod +x "$SLH/bin/git"
printf '{"model":{"display_name":"Opus 5.5"},"workspace":{"current_dir":"%s"}}' "$SLH/repo" >"$SLH/in.json"
HOME="$SLH" PATH="$SLH/bin:$PATH" python3 claude/statusline.py <"$SLH/in.json" >/dev/null
expect_fails "status line git calls never take git's index lock" grep -v -- '--no-optional-locks' "$SLH/git.log"
out="$(HOME="$SLH" SLOW_STATUS=1 PATH="$SLH/bin:$PATH" python3 claude/statusline.py <"$SLH/in.json" | plain)"
expect_has "a slow git status still shows the branch" "main" "$out"
# a transcript read in tiny chunks gives the same totals, with ids split across chunks
out="$(sl_input "$SLH/repo" "$TR" | HOME="$SLH" XDG_CACHE_HOME="$SLH/cache" ORBIT_STATUSLINE_CHUNK=150 python3 claude/statusline.py | plain)"
expect_has "chunked transcript reading counts each message once" "in 2.0k" "$out"
cache="$(find "$SLH/cache" -name 'statusline-*.json' | head -1)"
expect_eq "chunked reading saves its progress to the end" "$(wc -c <"$TR" | tr -d ' ')" "$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["offset"])' "$cache")"
before="$(stat -c %Y.%s "$cache")"; sleep 1.1
sl_input "$SLH/repo" "$TR" | HOME="$SLH" XDG_CACHE_HOME="$SLH/cache" python3 claude/statusline.py >/dev/null
expect_eq "nothing new in the transcript: the cache isn't rewritten" "$before" "$(stat -c %Y.%s "$cache")"
echo '[1,2]' >"$cache"
out="$(sl_input "$SLH/repo" "$TR" | HOME="$SLH" XDG_CACHE_HOME="$SLH/cache" python3 claude/statusline.py | plain)"
expect_has "a cache of the wrong shape is rebuilt" "in 2.0k" "$out"
printf '{ "model": "opus", oops }\n' >"$SLH/.claude/settings.json"
out="$(HOME="$SLH" python3 claude/statusline.py --install 2>&1)"; rc=$?
expect_eq "--install on a broken settings.json exits 1" "1" "$rc"
expect_has "and names the file" "settings.json" "$out"
expect_has "and says what to do" "fix or remove it" "$out"
expect_fails "and prints no traceback" grep -q Traceback <<<"$out"
echo '[]' >"$SLH/.claude/settings.json"
out="$(HOME="$SLH" python3 claude/statusline.py --install 2>&1)"; rc=$?
expect_eq "--install on a settings.json that isn't an object exits 1" "1 no-traceback" "$rc $(grep -q Traceback <<<"$out" && echo traceback || echo no-traceback)"
for t in gruvbox boxed pills table gauge; do
  out="$(COLUMNS=60 sl --theme "$t" --demo warning | plain)"
  widest="$(python3 -c 'import sys; print(max(len(l) for l in sys.stdin.read().splitlines()))' <<<"$out")"
  expect_eq "theme $t fits a 60-column terminal" "yes" "$( ((widest <= 56)) && echo yes || echo "no ($widest)")"
  expect_has "theme $t keeps the weekly limit when narrow" "86%" "$out"
done
out="$(COLUMNS=200 sl --demo normal | plain)"
expect_has "wide terminals keep everything" "in 1.2M" "$out"

section "orbit doctor: never starts VS Code"
VC="$(mktemp -d)"; printf '#!/bin/sh\nsleep 30\n' >"$VC/code"; chmod +x "$VC/code"; H5="$(new_home)"
out="$(cd "$H5" && HOME="$H5" PATH="$VC:$PATH" timeout 20 bash "$REPO/bin/orbit-doctor" --offline 2>&1 | plain)"; rc=$?
expect_has "doctor reports VS Code without running it (no server download)" "code" "$(grep -E '✓ code' <<<"$out")"
expect_fails "doctor doesn't time out on a slow 'code'" test "$rc" = 124

section "Claude status line: minor fixes"
MS="$(mktemp -d)"; mkdir -p "$MS/.config/orbit" "$MS/.claude" "$MS/c"
msl() { HOME="$MS" XDG_CONFIG_HOME="$MS/.config" XDG_CACHE_HOME="$MS/c" python3 claude/statusline.py "$@"; }
tj() { printf '{"session_id":"%s","transcript_path":"%s","model":{"display_name":"Opus 5.5"}}' "$1" "$2"; }
cp "$TR" "$MS/t1.jsonl"
out="$(tj s1 "$MS/t1.jsonl" | msl | plain)"; expect_has "transcript totals (first read)" "in 2.0k" "$out"
python3 -c 'import json
for i in range(12): print(json.dumps({"type":"assistant","message":{"id":"n%d"%i,"usage":{"input_tokens":500,"output_tokens":1}}}))' >"$MS/t1.jsonl"
out="$(tj s1 "$MS/t1.jsonl" | msl | plain)"
expect_has "a rewritten transcript is read again from the start" "in 6.0k" "$out"
python3 -c 'import json; print(json.dumps({"type":"assistant","message":{"id":"z","usage":{"input_tokens":9000,"output_tokens":1}}}))' >"$MS/t2.jsonl"
out1="$(tj "" "$MS/t2.jsonl" | msl | plain)"; out2="$(tj "" "$MS/t1.jsonl" | msl | plain)"; out3="$(tj "" "$MS/t2.jsonl" | msl | plain)"
expect_eq "sessions without an id don't share totals" "in 9.0k|in 6.0k|in 9.0k" \
  "$(grep -o 'in [0-9.]*k' <<<"$out1")|$(grep -o 'in [0-9.]*k' <<<"$out2")|$(grep -o 'in [0-9.]*k' <<<"$out3")"
touch -d '40 days ago' "$MS/c/orbit/statusline-old.json" 2>/dev/null || { mkdir -p "$MS/c/orbit"; echo '{}' >"$MS/c/orbit/statusline-old.json"; touch -d '40 days ago' "$MS/c/orbit/statusline-old.json"; }
tj s1 "$MS/t1.jsonl" | msl >/dev/null
expect_fails "cache files older than 30 days are removed" test -e "$MS/c/orbit/statusline-old.json"
out="$(printf '{"model":{"display_name":"O"},"context_window":{"used_percentage":22,"total_input_tokens":36000,"context_window_size":200000}}' | msl | plain)"
expect_has "context fraction matches the percentage (auto-compact window)" "22% (36k/164k)" "$out"
printf 'theme = pills\ncurrency=S$\n' >"$MS/.config/orbit/claude-statusline.conf"
expect_eq "--current reads a theme line with spaces" "pills" "$(msl --current)"
msl --set 2 >/dev/null
expect_eq "--set replaces a theme line with spaces (one theme line left)" "theme=boxed" "$(grep -i '^ *theme' "$MS/.config/orbit/claude-statusline.conf")"
printf '{\n  // keep me\n  "model": "opus" // and me\n}\n' >"$MS/.claude/settings.json"
msl --install >/dev/null
expect_has "--install keeps comments in settings.json" "// keep me" "$(cat "$MS/.claude/settings.json")"
expect_has "--install keeps trailing comments" "// and me" "$(cat "$MS/.claude/settings.json")"
expect_eq "--install with comments still sets the status line" "opus python3 ~/orbit/claude/statusline.py" \
  "$(python3 -c 'import sys; sys.path.insert(0,"windows"); from configure_windows_apps import load_jsonc; from pathlib import Path
d=load_jsonc(Path(sys.argv[1])); print(d["model"], d["statusLine"]["command"])' "$MS/.claude/settings.json")"
printf '{\n  // keep me\n  "statusLine": {"type": "command", "command": "other"},\n  "model": "opus"\n}\n' >"$MS/.claude/settings.json"
msl --install >/dev/null
expect_eq "--install replaces another status line and keeps comments" "keep|python3 ~/orbit/claude/statusline.py|opus" \
  "$(grep -q '// keep me' "$MS/.claude/settings.json" && echo keep)|$(python3 -c 'import sys; sys.path.insert(0,"windows"); from configure_windows_apps import load_jsonc; from pathlib import Path
d=load_jsonc(Path(sys.argv[1])); print(d["statusLine"]["command"]+"|"+d["model"])' "$MS/.claude/settings.json")"
GS="$(mktemp -d)"; git -C "$GS" init -q -b main; mkdir -p "$GS/bin"
printf '#!/bin/sh\necho x >>"%s/calls"\nexec "%s" "$@"\n' "$GS" "$(command -v git)" >"$GS/bin/git"; chmod +x "$GS/bin/git"
gin="$(printf '{"model":{"display_name":"O"},"workspace":{"current_dir":"%s"}}' "$GS")"
PATH="$GS/bin:$PATH" ORBIT_STATUSLINE_GIT_SLOW=0 msl <<<"$gin" >/dev/null; one="$(wc -l <"$GS/calls")"
PATH="$GS/bin:$PATH" ORBIT_STATUSLINE_GIT_SLOW=0 msl <<<"$gin" >/dev/null
expect_eq "slow git (e.g. on /mnt/c) is asked once per folder every few seconds" "$one" "$(wc -l <"$GS/calls" | tr -d ' ')"
rm -f "$MS"/c/orbit/git-*.json
PATH="$GS/bin:$PATH" msl <<<"$gin" >/dev/null; PATH="$GS/bin:$PATH" msl <<<"$gin" >/dev/null
expect_eq "fast git is asked every time (dirty marker never lags)" "$((one * 3))" "$(wc -l <"$GS/calls" | tr -d ' ')"
H4="$(new_home)"; cp zsh/zshrc "$H4/.zshrc"; mkdir -p "$H4/.claude"; echo '{}' >"$H4/.claude/settings.json"
printf '%s\n' gauge >"$ANS"
out="$(env HOME="$H4" XDG_CONFIG_HOME="$H4/.config" zsh -ic 'orbit claude-theme' <"$ANS" 2>&1)"
expect_has "orbit claude-theme accepts a theme name" "theme: gauge" "$out"
expect_has "orbit claude-theme shows the settings.json backup" "backup:" "$out"
printf '%s\n' 08 2 >"$ANS"
out="$(env HOME="$H4" XDG_CONFIG_HOME="$H4/.config" PATH="$CSTUB:$PATH" TTY_IN="$ANS" INSTALL_SH_NO_MAIN=1 ORBIT_DIR="$REPO" \
  bash -c 'source ./install.sh; choose_claude_theme; install_claude_statusline' 2>&1 | plain)"
expect_fails "installer: 08 gives no bash error" grep -q 'value too great' <<<"$out"
expect_has "installer: 08 is rejected, then 2 picks boxed" "Claude status line: boxed" "$out"
printf 'currency=S$\nusd_rate=1.35\n' >>"$H4/.config/orbit/claude-statusline.conf"
out="$(env HOME="$H4" XDG_CONFIG_HOME="$H4/.config" PATH="$CSTUB:$PATH" INSTALL_SH_NO_MAIN=1 ORBIT_DIR="$REPO" CLAUDE_THEME=2 \
  bash -c 'source ./install.sh; choose_claude_theme; install_claude_statusline' 2>&1 | plain)"
expect_has "installer names the currency in use" "costs show in S\$" "$out"
expect_eq "unattended install reads a theme line with spaces" "pills" \
  "$(printf 'theme = pills\n' >"$H4/.config/orbit/claude-statusline.conf"; env HOME="$H4" XDG_CONFIG_HOME="$H4/.config" PATH="$CSTUB:$PATH" INSTALL_SH_NO_MAIN=1 ORBIT_DIR="$REPO" YES=1 \
     bash -c 'source ./install.sh; choose_claude_theme; install_claude_statusline' >/dev/null 2>&1; HOME="$H4" XDG_CONFIG_HOME="$H4/.config" python3 claude/statusline.py --current)"

section "Installer: quit (q / Ctrl+Q) and skip (s) at any question"
QH="$(mktemp -d)"
src() {  # src '<code>': run code with install.sh sourced, answers from $ANS, in a temp HOME
  env HOME="$QH" XDG_CONFIG_HOME="$QH/.config" TTY_IN="$ANS" INSTALL_SH_NO_MAIN=1 ORBIT_DIR="$REPO" \
    bash -c "source ./install.sh; $1" 2>&1
}
printf '%s\n' q >"$ANS"; out="$(src 'choose_claude_theme; echo AFTER')"; rc=$?
expect_eq "q at the theme question quits (exit 0)" "0" "$rc"
expect_has "q before installing says nothing was installed" "Nothing installed" "$(plain <<<"$out")"
expect_fails "q stops right there" grep -q AFTER <<<"$out"
printf '%s\n' $'\x11' >"$ANS"; out="$(src 'choose_claude_theme; echo AFTER')"; rc=$?
expect_eq "Ctrl+Q at the theme question quits" "0 no-after" "$rc $(grep -q AFTER <<<"$out" && echo after || echo no-after)"
printf '%s\n' s >"$ANS"; out="$(src 'SELECTED[claude_statusline]=1; choose_claude_theme; echo "sel=${SELECTED[claude_statusline]:-none} skip=${SKIPPED[claude_statusline]:-0}"')"
expect_has "s at the theme question skips the status line" "sel=none skip=1" "$out"
printf '%s\n' s >"$ANS"; out="$(src 'SELECTED[claude_skills]=1; choose_skill_packs; echo "sel=${SELECTED[claude_skills]:-none} skip=${SKIPPED[claude_skills]:-0}"')"
expect_has "s at the skill packs question skips the skills" "sel=none skip=1" "$out"
printf '%s\n' n 1 $'\x11' >"$ANS"; out="$(src 'detect_env >/dev/null; choose_components; echo AFTER')"; rc=$?
expect_eq "Ctrl+Q at 'Install these?' quits" "0 no-after" "$rc $(grep -q AFTER <<<"$out" && echo after || echo no-after)"
printf '%s\n' q >"$ANS"
out="$(src 'exec 3<"$TTY_IN"; STEP_RESULTS=("✓ Git"); STEPS_TODO=(Fake Later); fake() { local a; read_answer a 3; }; run_step Fake fake; echo AFTER')"; rc=$?
out="$(plain <<<"$out")"
expect_eq "q inside a step quits (exit 0)" "0" "$rc"
expect_has "quit summary keeps what was done" "✓ Git" "$out"
expect_has "quit summary marks the current step stopped" "Fake (stopped)" "$out"
expect_has "quit summary lists what wasn't started" "Later (not started)" "$out"
printf '%s\n' s y >"$ANS"
out="$(src 'exec 3<"$TTY_IN"; STEPS_TODO=(Fake Next); fake() { local a; read_answer a 3 || return 1; }; nxt() { local a; read_answer a 3; echo "next-skip=$ORBIT_SKIP"; }; run_step Fake fake; run_step Next nxt; printf "%s\n" "${STEP_RESULTS[@]}"')"
out="$(plain <<<"$out")"
expect_has "s inside a step marks it skipped" "Fake (skipped)" "$out"
expect_has "a skip doesn't leak into the next step" "next-skip=0" "$out"
printf '%s\n' 2 n s >"$ANS"
HOME="$QH" git config --global user.name "Pat Dev"; before="$(cat "$QH/.gitconfig")"
out="$(src 'STEPS_TODO=("Git accounts (SSH)"); run_step "Git accounts (SSH)" setup_git_accounts; printf "%s\n" "${STEP_RESULTS[@]}"')"
expect_has "s in the git account questions skips the step" "Git accounts (SSH) (skipped)" "$(plain <<<"$out")"
expect_eq "skipping git accounts leaves git and SSH settings alone" "$before|no-accounts|no-ssh" \
  "$(cat "$QH/.gitconfig")|$([[ -e "$QH/.config/git/accounts" ]] && echo accounts || echo no-accounts)|$([[ -e "$QH/.ssh/config" ]] && echo ssh || echo no-ssh)"
printf '%s\n' 2 n q >"$ANS"
src 'STEPS_TODO=("Git accounts (SSH)"); run_step "Git accounts (SSH)" setup_git_accounts' >/dev/null; rc=$?
expect_eq "q in the git account questions quits and changes nothing" "0|$before|no-accounts" \
  "$rc|$(cat "$QH/.gitconfig")|$([[ -e "$QH/.config/git/accounts" ]] && echo accounts || echo no-accounts)"
out="$(timeout -s INT --preserve-status 1 env HOME="$QH" INSTALL_SH_NO_MAIN=1 ORBIT_DIR="$REPO" \
  bash -c 'source ./install.sh; term_setup; STEPS_TODO=(Slow After); run_step Slow sleep 5' 2>&1)"; rc=$?
expect_eq "Ctrl+C during a step stops with exit 130" "130" "$rc"
expect_has "Ctrl+C prints the summary" "After (not started)" "$(plain <<<"$out")"

if command -v script >/dev/null; then
  # A real (pseudo) terminal: keys are read one by one.
  # type_when_reading <ttyfile> <keys>: type only once the script's question is reading keys.
  # read_answer puts the terminal in raw mode (-icanon) only while it waits for a key; keys
  # typed before that go through the kernel's line editing (in the C locale, Backspace then
  # erases one byte of é), so a fixed sleep fails on a slow machine. Gives up after 15 s.
  type_when_reading() {
    local i dev
    for ((i = 0; i < 150; i++)); do
      dev="$(cat "$1" 2>/dev/null)"
      [[ -n "$dev" ]] && grep -q -- '-icanon' <<<"$(stty -a -F "$dev" 2>/dev/null)" && break
      sleep 0.1
    done
    printf '%b' "$2"
  }
  PTYS="$(mktemp)"
  printf 'tty >%q\ncd %q\nINSTALL_SH_NO_MAIN=1 bash -c '"'"'source ./install.sh; term_setup; exec 4</dev/tty; read_answer a 4; echo "ANSWER=[$a]"'"'"'\nstty -a\n' "$PTYS.tty" "$REPO" >"$PTYS"
  pty() { rm -f "$PTYS.tty"; type_when_reading "$PTYS.tty" "$1" | timeout 15 script -qec "bash $PTYS" /dev/null | tr -d '\r' | sed $'s/\e\\[[0-9;]*m//g'; }
  out="$(pty 'ab\x7fc\r')"
  expect_has "terminal: typing and backspace give the right answer" "ANSWER=[ac]" "$out"
  out="$(pty '1\x1b[A\r')"
  expect_has "terminal: arrow keys are ignored and Enter still submits" "ANSWER=[1]" "$out"
  out="$(pty 'ab\x11')"
  expect_has "terminal: Ctrl+Q quits at once, without Enter" "Nothing installed" "$out"
  expect_fails "terminal: Ctrl+Q leaves no answer behind" grep -q 'ANSWER=' <<<"$out"
  check "terminal: settings are restored after quitting" grep -Eq '(^|[[:space:]])ixon' <<<"$out"  # stty may wrap ixon to a line start
else
  skip "terminal key tests" "script (util-linux) not installed"
fi

section "Installer quit/skip: review fixes"
QH2="$(mktemp -d)"
printf '%s\n' 2 n "" "" "Pat Dev" pat@personal.test "" "" "" pat@work.test "" q >"$ANS"
env HOME="$QH2" TTY_IN="$ANS" INSTALL_SH_NO_MAIN=1 ORBIT_DIR="$REPO" \
  bash -c 'source ./install.sh; STEPS_TODO=(G); run_step G setup_git_accounts' >/dev/null 2>&1
expect_eq "quitting in account 2's questions creates no SSH keys" "" "$(find "$QH2/.ssh" -name 'id_*' 2>/dev/null)"
expect_fails "quitting in account 2's questions creates no repo folder" test -d "$QH2/work"
if command -v script >/dev/null; then
  ZS="$(mktemp -d)"; printf '#!/bin/sh\necho STUBZSH; stty -a\n' >"$ZS/zsh"; chmod +x "$ZS/zsh"
  printf 'cd %q\nPATH=%q:$PATH INSTALL_SH_NO_MAIN=1 bash -c '"'"'source ./install.sh; term_setup; reload_shell'"'"'\n' "$REPO" "$ZS" >"$ZS/run"
  out="$(timeout 15 script -qec "bash $ZS/run" /dev/null </dev/null | tr -d '\r')"
  expect_has "the reloaded shell starts" "STUBZSH" "$out"
  expect_fails "the reloaded shell gets the terminal's flow control back" grep -q -- '-ixon' <<<"$out"
  SP="$(mktemp -d)"
  printf 'cd %q\nINSTALL_SH_NO_MAIN=1 bash -c '"'"'source ./install.sh; term_setup; STEPS_TODO=(Slow); run_step Slow spin "slow thing" nohup sleep 30.77'"'"'\n' "$REPO" >"$SP/run"
  (sleep 3; printf '\x03') | timeout 15 script -qec "bash $SP/run" /dev/null >/dev/null 2>&1
  expect_fails "Ctrl+C during a spinner stops the command too" pgrep -f 'sleep 30.77'
  pkill -f 'sleep 30.77' 2>/dev/null
  printf 'cd %q\nINSTALL_SH_NO_MAIN=1 bash -c '"'"'source ./install.sh; exec 3</dev/tty; ask v "Name"; echo "rc=$?"'"'"'\n' "$REPO" >"$SP/eof"
  out="$( (sleep 2; printf '\x04') | timeout 15 script -qec "bash $SP/eof" /dev/null | tr -d '\r')"
  expect_has "Ctrl+D (end of input) at a question returns instead of asking forever" "rc=1" "$out"
fi

section "Installer quit/skip: Ctrl+C at questions and minor fixes"
expect_has "the menu offers Ctrl+C to quit (works in herdr too)" "Ctrl+C to quit" "$(grep -o 'install everything in this list?[^"]*' install.sh)"
if command -v script >/dev/null; then
  MN="$(mktemp -d)"
  # mkpty <file> <env/redirect prefix> <code after source>: a pty script running install.sh code;
  # it writes its terminal's name to <file>.tty so ptyrun can tell when the question is reading
  mkpty() { printf 'tty >%q\ncd %q\n%s INSTALL_SH_NO_MAIN=1 bash -c '"'"'source ./install.sh; %s'"'"' %s\necho "rc=$?"\nstty -a\n' "$1.tty" "$REPO" "$2" "$3" "$4" >"$1"; }
  ptyrun() { rm -f "$1.tty"; type_when_reading "$1.tty" "$2" | timeout 20 script -qec "bash $1" /dev/null | tr -d '\r' | sed $'s/\e\\[[0-9;]*m//g'; }
  RA='term_setup; exec 4</dev/tty; read_answer a 4; echo "ANSWER=[$a]"'
  mkpty "$MN/plain" "" "$RA" ""
  out="$(ptyrun "$MN/plain" '\x03')"
  expect_has "terminal: Ctrl+C at a question quits cleanly" "Nothing installed" "$out"
  expect_has "terminal: Ctrl+C exits 130" "rc=130" "$out"
  check "terminal: settings are restored after Ctrl+C" grep -Eq '(^|[[:space:]])ixon' <<<"$out"  # stty may wrap ixon to a line start
  out="$(ptyrun "$MN/plain" 'abc\x15xy\r')"
  expect_has "terminal: Ctrl+U clears the answer" "ANSWER=[xy]" "$out"
  out="$(ptyrun "$MN/plain" 'foo bar\x17baz\r')"
  expect_has "terminal: Ctrl+W deletes the last word" "ANSWER=[foo baz]" "$out"
  out="$(ptyrun "$MN/plain" '中\x7fok\r')"
  expect_has "terminal: backspace over a wide character gives the right answer" "ANSWER=[ok]" "$out"
  expect_has "terminal: backspace over a wide character erases two columns" $'\b \b\b \b' "$out"
  mkpty "$MN/clocale" "LC_ALL=C" "$RA" ""
  out="$(ptyrun "$MN/clocale" 'é\x7fx\r')"
  expect_has "terminal: backspace over é works in the C locale" "ANSWER=[x]" "$out"
  mkpty "$MN/redirected" "" "$RA" "</dev/null"
  out="$(ptyrun "$MN/redirected" 'a\x11')"
  expect_has "terminal: Ctrl+Q works when stdin is redirected" "Nothing installed" "$out"
  mkpty "$MN/flush" "" 'term_setup; exec 4</dev/tty; spin "busy" sleep 5; read_answer a 4; echo "ANSWER=[$a]"' ""
  out="$( (sleep 3; printf '\x11zz\r'; sleep 7; printf 'ok\r') | timeout 25 script -qec "bash $MN/flush" /dev/null | tr -d '\r' | sed $'s/\e\\[[0-9;]*m//g')"
  expect_has "keys pressed during a long step are not taken as answers" "ANSWER=[ok]" "$out"
fi
QH3="$(mktemp -d)"; FIFO="$QH3/answers"; mkfifo "$FIFO"
# A named pipe continues where it left off when reopened, like a terminal (a file starts over).
{ printf '%s\n' 2 n "" "" "Pat Dev" pat@personal.test "" 3 "" pat@work.test "" "" "" s ""; sleep 20; } >"$FIFO" &
FIFO_WRITER=$!
out="$(HOME="$QH3" PATH="$STUB:/usr/bin:/bin" TTY_IN="$FIFO" INSTALL_SH_NO_MAIN=1 ORBIT_DIR="$REPO" \
  bash -c 'source ./install.sh; STEPS_TODO=(G); run_step G setup_git_accounts' 2>&1 | sed $'s/\e\\[[0-9;]*m//g')"
expect_eq "s at 'Try again?' skips adding the remaining keys" "1" "$(grep -c 'Press Enter once' <<<"$out")"
expect_has "and says so" "skipped adding the keys" "$out"
kill "$FIFO_WRITER" 2>/dev/null
printf '%s\n' s >"$ANS"
out="$(src 'STEPS_TODO=(F); f() { local a; exec 3<"$TTY_IN"; read_answer a 3 || return 1; }; run_step F f >/dev/null; [[ -e /proc/$$/fd/3 ]] && echo fd3=open || echo fd3=closed')"
expect_has "a skipped step leaves no answer file open" "fd3=closed" "$out"

section "SSH login check: Azure DevOps"
AZ="$(mktemp -d)"
# Azure DevOps accepts the key, then refuses a shell: that reply means the login works.
printf '#!/bin/sh\necho "shell request failed on channel 0" >&2; exit 1\n' >"$AZ/ssh"
printf '#!/bin/sh\nexit 0\n' >"$AZ/ssh-keyscan"; chmod +x "$AZ/ssh" "$AZ/ssh-keyscan"
H6="$(new_home)"; ssh-keygen -q -t ed25519 -N "" -f "$H6/.ssh/id_w" >/dev/null
sed -i 's/|github.com|github-work|/|ssh.dev.azure.com|ssh.dev.azure.com|/' "$H6/.config/git/accounts"
out="$(cd "$H6" && HOME="$H6" PATH="$AZ:$PATH" bash "$REPO/bin/orbit-doctor" 2>&1 | plain)"
expect_has "doctor: Azure's 'shell request failed' reply counts as a working login" "SSH login works" "$(grep -A4 '^  work' <<<"$out")"
expect_fails "doctor: no SSH login failure for Azure" grep -q 'SSH login failed: shell request' <<<"$out"
AH="$(mktemp -d)"
printf '%s\n' 1 n "" 3 "Pat Dev" pat@work.test "" "" >"$ANS"
out="$(HOME="$AH" PATH="$AZ:/usr/bin:/bin" TTY_IN="$ANS" INSTALL_SH_NO_MAIN=1 ORBIT_DIR="$REPO" \
  bash -c 'source ./install.sh; setup_git_accounts' 2>&1 | plain)"
expect_has "installer: Azure's 'shell request failed' reply counts as a working login" "SSH login works" "$out"

section "GitHub CLI (item 14)"
GH="$(mktemp -d)"; GHL="$GH/log"; mkdir -p "$GH/bin"
# sudo: log the command (and what is piped to tee); "installing" gh drops a gh stub on PATH.
cat >"$GH/bin/sudo" <<STUB
#!/bin/sh
echo "SUDO \$*" >>"$GHL"
[ "\$1" = tee ] && sed 's/^/TEE /' >>"$GHL"
case "\$*" in *"apt-get install"*" gh"*) printf '#!/bin/sh\ncase "\$1" in --version) echo "gh version 9.9.9 (2026-12-01)";; *) exit 1;; esac\n' >"$GH/bin/gh"; chmod +x "$GH/bin/gh";; esac
exit 0
STUB
printf '#!/bin/sh\nwhile [ $# -gt 0 ]; do [ "$1" = -o ] && { shift; echo KEY >"$1"; }; shift; done\nexit 0\n' >"$GH/bin/curl"
printf '#!/bin/sh\necho amd64\n' >"$GH/bin/dpkg"; chmod +x "$GH/bin/"*
# /usr/bin and /bin without a real gh (this machine or CI may have one), for PATH below.
NOGH="$GH/nogh"; mkdir -p "$NOGH"
for f in /usr/bin/* /bin/*; do b="${f##*/}"; [[ "$b" == gh || -e "$NOGH/$b" ]] || ln -s "$f" "$NOGH/$b"; done
expect_eq "github_cli is item 14, last in the menu" "14" \
  "$(INSTALL_SH_NO_MAIN=1 bash -c 'source ./install.sh; component_number github_cli' 2>&1)"
out="$(HOME="$(mktemp -d)" PATH="$GH/bin:$NOGH" INSTALL_SH_NO_MAIN=1 ORBIT_DIR="$REPO" \
  bash -c 'source ./install.sh; install_github_cli' 2>&1 | plain)"; rc=$?
expect_eq "install_github_cli succeeds" "0" "$rc"
expect_has "uses GitHub's signed apt repo" "TEE deb [arch=amd64 signed-by=/etc/apt/keyrings/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main" "$(cat "$GHL")"
expect_has "installs gh with apt" "apt-get install -y -qq gh" "$(cat "$GHL")"
expect_has "says what it installed" "installed gh version 9.9.9" "$out"
expect_has "ends with the one-time login command" "gh auth login --git-protocol ssh --skip-ssh-key" "$out"
: >"$GHL"
out="$(HOME="$(mktemp -d)" PATH="$GH/bin:$NOGH" INSTALL_SH_NO_MAIN=1 ORBIT_DIR="$REPO" \
  bash -c 'source ./install.sh; install_github_cli' 2>&1 | plain)"
expect_has "re-running says already installed" "GitHub CLI already installed" "$out"
expect_eq "re-running runs no apt" "" "$(cat "$GHL")"
printf '#!/bin/sh\ncase "$*" in --version) echo "gh version 9.9.9 (2026-12-01)";; "auth token") echo tok;; "config get -h github.com user") echo YOUR_GITHUB_USERNAME;; *) exit 1;; esac\n' >"$GH/bin/gh"
out="$(HOME="$(mktemp -d)" PATH="$GH/bin:$NOGH" INSTALL_SH_NO_MAIN=1 ORBIT_DIR="$REPO" \
  bash -c 'source ./install.sh; install_github_cli' 2>&1 | plain)"
expect_has "logged in: says so instead of the login command" "logged in to GitHub as YOUR_GITHUB_USERNAME" "$out"
H7="$(new_home)"
out="$(cd "$H7" && HOME="$H7" PATH="$GH/bin:$NOGH" bash "$REPO/bin/orbit-doctor" --offline 2>&1 | plain)"
expect_has "doctor: gh logged in shows the account" "gh  gh version 9.9.9 (2026-12-01), logged in as YOUR_GITHUB_USERNAME" "$out"
printf '#!/bin/sh\ncase "$*" in --version) echo "gh version 9.9.9 (2026-12-01)";; *) exit 1;; esac\n' >"$GH/bin/gh"
out="$(cd "$H7" && HOME="$H7" PATH="$GH/bin:$NOGH" bash "$REPO/bin/orbit-doctor" --offline 2>&1 | plain)"
expect_has "doctor: gh not logged in is a warning" "GitHub CLI isn't logged in" "$out"
expect_has "doctor: with the login command as the fix" "gh auth login --git-protocol ssh --skip-ssh-key" "$out"
out="$(cd "$H7" && HOME="$H7" PATH="$NOGH" bash "$REPO/bin/orbit-doctor" --offline 2>&1 | plain)"
expect_has "doctor: gh missing is optional" "gh not installed (optional)" "$out"
expect_has "README lists item 14" "| 14 | **GitHub CLI** |" "$(cat README.md)"

section "GitHub CLI: log in during the install"
GL="$(mktemp -d)"; mkdir -p "$GL/bin" "$GL/home/.config/git"
printf 'personal|Pat Dev|pat@personal.test|github.com|github.com||%s/.ssh/id_p|u\n' "$GL/home" >"$GL/home/.config/git/accounts"
# gh that is installed but not logged in; logs every call and what it read from the terminal
printf '#!/bin/sh\necho "GH $* BROWSER=$GH_BROWSER" >>"%s/log"\ncase "$*" in --version) echo "gh version 9.9.9";; "auth login"*) read x; echo "GOT-TTY" >>"%s/log"; exit ${GH_FAIL:-0};; *) exit 1;; esac\n' "$GL" "$GL" >"$GL/bin/gh"
chmod +x "$GL/bin/gh"
gl() { env HOME="$GL/home" PATH="$GL/bin:$NOGH" TTY_IN="$ANS" INSTALL_SH_NO_MAIN=1 ORBIT_DIR="$REPO" "$@" bash -c "source ./install.sh; $GLCODE" 2>&1 | plain; }
GLCODE='SELECTED[github_cli]=1; choose_github_login; echo "want=$GH_LOGIN_WANTED sel=${SELECTED[github_cli]:-none}"'
printf '\n' >"$ANS"; out="$(gl)"
expect_has "login question is asked" "Log in to GitHub with gh now?" "$out"
expect_has "Enter means yes" "want=1 sel=1" "$out"
printf 'n\n' >"$ANS"; expect_has "n means no login" "want=0 sel=1" "$(gl)"
printf 'maybe\ny\n' >"$ANS"; out="$(gl)"
expect_has "an unclear answer asks again" "answer y or n" "$out"
expect_has "then y means yes" "want=1" "$out"
printf 's\n' >"$ANS"; expect_has "s skips the GitHub CLI item" "want=0 sel=none" "$(gl)"
printf 'q\n' >"$ANS"; expect_has "q quits" "Nothing installed" "$(gl)"
printf 'y\n' >"$ANS"; out="$(gl YES=1)"
expect_fails "unattended (YES=1): no question" grep -q "Log in to GitHub" <<<"$out"
expect_has "unattended (YES=1): no login" "want=0" "$out"
expect_has "GH_LOGIN=1 answers yes without asking" "want=1" "$(gl GH_LOGIN=1 YES=1)"
printf '#!/bin/sh\ncase "$*" in "auth token") echo tok;; *) exit 1;; esac\n' >"$GL/bin/gh.in"
mkdir -p "$GL/in"; cp "$GL/bin/gh.in" "$GL/in/gh"; chmod +x "$GL/in/gh"
printf 'y\n' >"$ANS"; out="$(env HOME="$GL/home" PATH="$GL/in:$NOGH" TTY_IN="$ANS" INSTALL_SH_NO_MAIN=1 ORBIT_DIR="$REPO" bash -c "source ./install.sh; $GLCODE" 2>&1 | plain)"
expect_fails "already logged in: no question" grep -q "Log in to GitHub" <<<"$out"
printf '\n' >"$ANS"; : >"$GL/log"
GLCODE='GH_LOGIN_WANTED=1; install_github_cli; echo "rc=$?"'
out="$(gl)"
expect_has "login runs gh auth login over SSH with no new key" "GH auth login --hostname github.com --git-protocol ssh --skip-ssh-key --web" "$(cat "$GL/log")"
expect_has "gh reads its prompts from the terminal" "GOT-TTY" "$(cat "$GL/log")"
expect_has "says which GitHub account to sign in as" 'sign in as your "personal" GitHub account' "$out"
: >"$GL/log"; out="$(gl WIN_OK=1)"
expect_has "on WSL the browser opens through Windows" "BROWSER=rundll32.exe url.dll,FileProtocolHandler" "$(grep 'auth login' "$GL/log")"
out="$(gl GH_FAIL=1)"
expect_has "a failed login still counts as installed" "rc=0" "$out"
expect_has "a failed login says how to log in later" "gh auth login --git-protocol ssh --skip-ssh-key" "$out"
: >"$GL/log"; GLCODE='GH_LOGIN_WANTED=0; install_github_cli; echo "rc=$?"'; gl >/dev/null
expect_fails "no login when you said no" grep -q "auth login" "$GL/log"
expect_has "main asks the login question when item 14 is picked" "choose_github_login" "$(grep -n 'SELECTED\[github_cli\]' install.sh)"

# ---------------------------------------------------------------------------------
printf '\n%d passed, %d failed, %d skipped\n' "$PASS" "$FAIL" "$SKIPPED"
((FAIL == 0))
