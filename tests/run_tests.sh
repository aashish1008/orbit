#!/usr/bin/env bash
# ------------------------------------------------------------------------------
# orbit tests: run locally (bash tests/run_tests.sh) and in GitHub Actions.
# Everything runs in throwaway HOME folders; your real config is never touched.
# Needs: bash, zsh, git, python3, shellcheck, ssh-keygen; oh-my-posh is optional
# locally (its checks are skipped when it's missing) and required in CI.
# ------------------------------------------------------------------------------
set -uo pipefail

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
check "shellcheck bin/* tests/*.sh" shellcheck bin/orbit-account bin/orbit-doctor bin/orbit-uninstall tests/run_tests.sh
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
for w in --reload account doctor uninstall; do expect_has "orbit --help lists $w" "$w" "$out"; done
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

section "orbit uninstall (SKIP_WINDOWS=1; never answers yes to changing the login shell)"
H="$(new_home)"; mkdir -p "$H/.config/posh" "$H/office"
echo "# my old zshrc" >"$H/.zshrc.bak.20260101000000"
ln -s "$H/orbit/zsh/zshrc" "$H/.zshrc"; ln -s "$H/orbit/posh/orbit.omp.json" "$H/.config/posh/orbit.omp.json"
acct --restore <<<"$H/work|work" >/dev/null; acct work "$H/office" >/dev/null
printf 'Host mine\n  User me\n# >>> orbit git accounts >>>\nHost github.com\n# <<< orbit git accounts <<<\nHost other\n' >"$H/.ssh/config"
touch "$H/.ssh/id_p"
un() { HOME="$H" SKIP_WINDOWS=1 TTY_IN="$ANS" bash "$REPO/bin/orbit-uninstall"; }
out="$(HOME="$H" SKIP_WINDOWS=1 bash "$REPO/bin/orbit-uninstall" --dry-run 2>&1)"
expect_has "dry run shows the plan" "restore" "$out"
expect_eq "dry run changes nothing" "$H/orbit/zsh/zshrc" "$(readlink "$H/.zshrc")"
printf '%s\n' n >"$ANS"; un >/dev/null 2>&1
expect_eq "answering no to Start changes nothing" "$H/orbit/zsh/zshrc" "$(readlink "$H/.zshrc")"
# The "switch back to bash?" question is only asked when the login shell is zsh
# (it's bash on CI machines); answer it NO, so the real login shell never changes.
if [[ "$(getent passwd "$USER" | cut -d: -f7)" == */zsh ]]; then
  printf '%s\n' y y n y y >"$ANS"     # start, links, bash=NO, git, ssh
else
  printf '%s\n' y y y y >"$ANS"       # start, links, git, ssh
fi
un >/dev/null 2>&1
expect_eq "old ~/.zshrc is restored from its backup" "# my old zshrc" "$(cat "$H/.zshrc")"
expect_fails "prompt theme link is removed" test -e "$H/.config/posh/orbit.omp.json"
expect_eq "folder rules are removed" "0" "$(grep -c includeIf "$H/.gitconfig")"
expect_eq "global git email is kept" "pat@personal.test" "$(HOME="$H" git config --global user.email)"
expect_fails "accounts file is removed" test -e "$H/.config/git/accounts"
expect_eq "only orbit's block leaves ~/.ssh/config" "Host mine|  User me|Host other" "$(paste -sd'|' "$H/.ssh/config")"
check "SSH keys are kept" test -e "$H/.ssh/id_p"
saved="$(find "$H"/orbit-uninstall-* -type f -o -type l | sed "s|$H/orbit-uninstall-[0-9]*/||" | sort | paste -sd' ')"
expect_eq "everything changed is saved first" ".config/git/accounts .config/git/accounts.d/work.gitconfig .config/posh/orbit.omp.json .gitconfig .ssh/config .zshrc" "$saved"

section "Windows settings: apply, then undo (fake settings files)"
W="$(mktemp -d)"; mkdir -p "$W/la/Packages/Microsoft.WindowsTerminal_8wekyb3d8bbwe/LocalState" "$W/ad/Code/User"
WT="$W/la/Packages/Microsoft.WindowsTerminal_8wekyb3d8bbwe/LocalState/settings.json"
printf '{\n  // a comment\n  "profiles": {"defaults": {"opacity": 90}, "list": []},\n  "schemes": [{"name": "Mine"}]\n}\n' >"$WT"
printf '{"editor.fontSize": 15}\n' >"$W/ad/Code/User/settings.json"
wapp() { python3 windows/configure_windows_apps.py --font "JetBrainsMono Nerd Font" --localappdata "$W/la" --appdata "$W/ad" "$@" >/dev/null; }
jq_py() { python3 -c 'import json,sys; print(json.dumps(json.load(open(sys.argv[1])), sort_keys=True))' "$1"; }
wapp; expect_has "apply sets the Terminal font" "JetBrainsMono Nerd Font" "$(jq_py "$WT")"
wapp --undo
expect_eq "undo leaves only your own Terminal settings" '{"profiles": {"defaults": {"opacity": 90}, "list": []}, "schemes": [{"name": "Mine"}]}' "$(jq_py "$WT")"
expect_eq "undo leaves only your own VS Code settings" '{"editor.fontSize": 15}' "$(jq_py "$W/ad/Code/User/settings.json")"

# ---------------------------------------------------------------------------------
printf '\n%d passed, %d failed, %d skipped\n' "$PASS" "$FAIL" "$SKIPPED"
((FAIL == 0))
