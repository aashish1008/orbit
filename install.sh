#!/usr/bin/env bash
# ------------------------------------------------------------------------------
# orbit: one-command WSL dev setup
#
# Installs and configures:
#   zsh (default shell) + autosuggestions + syntax highlighting
#   git + any number of git accounts over SSH (asked interactively)
#   oh-my-posh (custom Gruvbox theme), JetBrainsMono Nerd Font
#   Miniconda, zoxide, herdr, Claude Code + Claude skill packs (superpowers, Matt Pocock)
#   VS Code on Windows, with the WSL + Python extensions
#   Windows Terminal + VS Code terminal set to the Nerd Font (Gruvbox colours)
#
# Usage (fresh machine):
#   curl -fsSL https://raw.githubusercontent.com/YOUR_GITHUB_USERNAME/orbit/main/install.sh | bash
# or, from a clone:
#   ./install.sh
#
# You'll see what it installs and choose: everything, or just the numbers you pick.
#
# Optional env flags:
#   YES=1                             install everything without asking
#   COMPONENTS="zsh,git,miniconda"    install only these, without asking
#                                     (zsh git git_accounts oh_my_posh nerd_font miniconda
#                                      zoxide herdr claude_code claude_skills claude_statusline
#                                      github_cli
#                                      vscode windows_apps)
#   SKILL_PACKS="superpowers,mattpocock"  Claude skill packs to install without asking (or "none")
#   CLAUDE_THEME=gauge                Claude status line theme without asking (1-5 or a name)
#   GH_LOGIN=1                        log in to GitHub with gh without asking (0 = don't)
#   SKIP_WINDOWS=1                    skip all Windows-side steps (fonts, VS Code, terminal)
#   SKIP_TERMINAL_THEME=1             set the font in Windows Terminal but leave its colours alone
#   ORBIT_REPO=<git url>           repo to clone when run via curl
#   ORBIT_DIR=<path>               where the repo lives (default ~/orbit)
#
# Safe to re-run: every step checks what is already installed.
# ------------------------------------------------------------------------------
set -uo pipefail

ORBIT_REPO="${ORBIT_REPO:-https://github.com/YOUR_GITHUB_USERNAME/orbit.git}"
ORBIT_DIR="${ORBIT_DIR:-$HOME/orbit}"
NERD_FONT="${NERD_FONT:-JetBrainsMono}"            # Nerd Fonts release asset name
NERD_FONT_FACE="${NERD_FONT_FACE:-JetBrainsMono Nerd Font}"
LOCAL_BIN="$HOME/.local/bin"

# ---------- logging ------------------------------------------------------------
c_reset=$'\e[0m'; c_green=$'\e[38;2;184;187;38m'; c_yellow=$'\e[38;2;250;189;47m'
c_red=$'\e[38;2;251;73;52m'; c_blue=$'\e[38;2;131;165;152m'; c_gray=$'\e[38;2;146;131;116m'
log_step() { printf '\n%s==>%s %s\n' "$c_blue" "$c_reset" "$*"; }
log_info() { printf '    %s%s%s\n' "$c_gray" "$*" "$c_reset"; }
log_ok()   { printf '    %s✓%s %s\n' "$c_green" "$c_reset" "$*"; }
log_warn() { printf '    %s!%s %s\n' "$c_yellow" "$c_reset" "$*"; }
log_err()  { printf '    %s✗%s %s\n' "$c_red" "$c_reset" "$*"; }

have() { command -v "$1" >/dev/null 2>&1; }

# ---------- quit (q / Ctrl+C / Ctrl+Q) and skip (s) at any question ---------------
declare -a STEP_RESULTS=()
declare -a STEPS_TODO=()      # names of the steps still to run, in order (for the quit summary)
declare -A SKIPPED=()         # component keys skipped from their own question
ORBIT_SKIP=0                  # set by read_answer when the user typed s
ANSWER_CAN_SKIP=0             # 1 where s means "skip this item"
INSTALL_STARTED=0
TTY_SAVED=""
SPIN_PID=""; SPIN_LOG=""
READ_LOCALE=""                # C.UTF-8 when the locale isn't UTF-8 (set by term_setup)
FLUSH_INPUT=0                 # 1 after a long step: drop keys pressed while it ran

# Switch off the terminal's XON/XOFF while orbit runs, so Ctrl+Q reaches it
# (otherwise the terminal swallows it as "resume output"). Restored on exit.
term_setup() {
  trap 'quit_installer "Stopped (Ctrl+C)." 130' INT
  # Answers are read in UTF-8 even under LANG=C, so backspace removes whole characters.
  if [[ "$(locale charmap 2>/dev/null)" != UTF-8 ]] && grep -qix 'c\.utf-\?8' <<<"$(locale -a 2>/dev/null)"; then
    READ_LOCALE=C.UTF-8
  fi
  # The questions read /dev/tty (even when stdin is redirected), so set that terminal up.
  [[ -z "${TTY_IN:-}" ]] && { : </dev/tty; } 2>/dev/null || return 0
  TTY_SAVED="$(stty -g </dev/tty 2>/dev/null)" || return 0
  stty -ixon </dev/tty 2>/dev/null || true
  trap term_restore EXIT
}
# Put the terminal back. bash skips the EXIT trap on exec, so call this before each exec.
term_restore() { [[ -n "$TTY_SAVED" ]] && stty "$TTY_SAVED" </dev/tty 2>/dev/null; return 0; }

# Characters that take two columns on screen (CJK, Hangul, full-width forms, emoji).
is_wide() {
  local n; printf -v n '%d' "'$1" 2>/dev/null || return 1
  ((n >= 0x1100 && n <= 0x115F)) || ((n >= 0x2E80 && n <= 0xA4CF)) || ((n >= 0xAC00 && n <= 0xD7A3)) \
    || ((n >= 0xF900 && n <= 0xFAFF)) || ((n >= 0xFE30 && n <= 0xFE4F)) || ((n >= 0xFF00 && n <= 0xFF60)) \
    || ((n >= 0xFFE0 && n <= 0xFFE6)) || ((n >= 0x1F300 && n <= 0x1FAFF)) || ((n >= 0x20000 && n <= 0x3FFFD))
}

# Stop now. Prints what was done, the step that was stopped and what never started.
# shellcheck disable=SC2120  # the trap in term_setup passes a message and exit code
quit_installer() {
  local msg="${1:-Stopped.}" code="${2:-0}" n
  trap - INT
  if [[ -n "${SPIN_PID:-}" ]]; then   # a command running behind the spinner: stop it too
    pkill -TERM -P "$SPIN_PID" 2>/dev/null; kill -TERM "$SPIN_PID" 2>/dev/null
    wait "$SPIN_PID" 2>/dev/null; rm -f "${SPIN_LOG:-}"; SPIN_PID=""
    printf '\r\e[K'
  fi
  printf '\n'
  if [[ "$INSTALL_STARTED" != 1 && ${#STEP_RESULTS[@]} -eq 0 ]]; then
    printf '  Nothing installed. Bye!\n'; exit "$code"
  fi
  printf '  %s%s%s\n\n%sSummary%s\n' "$c_yellow" "$msg" "$c_reset" "$c_blue" "$c_reset"
  ((${#STEP_RESULTS[@]})) && printf '  %s\n' "${STEP_RESULTS[@]}"
  for n in "${!STEPS_TODO[@]}"; do
    if ((n == 0)) && [[ -n "${CURRENT_STEP:-}" ]]; then
      printf '  %s– %s (stopped)%s\n' "$c_gray" "${STEPS_TODO[$n]}" "$c_reset"
    else
      printf '  %s– %s (not started)%s\n' "$c_gray" "${STEPS_TODO[$n]}" "$c_reset"
    fi
  done
  printf '\n  %sRe-run ./install.sh any time to finish.%s\n' "$c_gray" "$c_reset"
  exit "$code"
}

# read_answer VAR FD: one answer from fd FD (the terminal, or TTY_IN in tests).
# q, quit, Ctrl+C or Ctrl+Q quits; s or skip returns 2 where ANSWER_CAN_SKIP=1.
# Returns 1 when there is nothing more to read.
read_answer() {
  local __var="$1" __fd="${2:-4}" __line="" __ch __junk __done=0
  if [[ -t "$__fd" ]]; then
    [[ -n "$READ_LOCALE" ]] && local LC_ALL="$READ_LOCALE"
    if [[ "$FLUSH_INPUT" == 1 ]]; then   # keys pressed during a long step aren't answers
      while read -rsn1 -t 0.05 -u "$__fd" __junk; do :; done
      FLUSH_INPUT=0
    fi
    # Key by key, so Ctrl+Q acts at once; echo what is typed, handle line editing.
    __rub() { local c="${__line: -1}"; __line="${__line%?}"; if is_wide "$c"; then printf '\b \b\b \b'; else printf '\b \b'; fi; }
    while IFS= read -rsn1 -u "$__fd" __ch; do
      case "$__ch" in
        ""|$'\r') __done=1; break ;;                  # Enter
        $'\x11') quit_installer ;;                    # Ctrl+Q
        $'\x04') [[ -z "$__line" ]] && break ;;        # Ctrl+D on an empty line: end of input
        $'\x7f'|$'\b') [[ -n "$__line" ]] && __rub ;;  # Backspace
        $'\x15') while [[ -n "$__line" ]]; do __rub; done ;;  # Ctrl+U: clear the answer
        $'\x17') while [[ "$__line" == *" " ]]; do __rub; done   # Ctrl+W: delete the last word
                 while [[ -n "$__line" && "$__line" != *" " ]]; do __rub; done ;;
        $'\e')                                       # arrow keys etc.: ESC [ … letter; ignore
          read -rsn1 -t 0.05 -u "$__fd" __junk || continue
          if [[ "$__junk" == "[" || "$__junk" == O ]]; then
            while read -rsn1 -t 0.05 -u "$__fd" __junk; do [[ "$__junk" == [[:alpha:]~] ]] && break; done
          fi ;;
        [[:cntrl:]]) ;;
        *) __line+="$__ch"; printf '%s' "$__ch" ;;
      esac
    done
    printf '\n'
    ((__done)) || return 1   # Ctrl+D or the terminal went away
  else
    IFS= read -r -u "$__fd" __line || return 1
    [[ "$__line" == *$'\x11'* ]] && quit_installer
  fi
  local __t="${__line//[[:space:]]/}"
  [[ "${__t,,}" == q || "${__t,,}" == quit ]] && quit_installer
  if [[ "$ANSWER_CAN_SKIP" == 1 && ( "${__t,,}" == s || "${__t,,}" == skip ) ]]; then
    ORBIT_SKIP=1; printf -v "$__var" '%s' ""; return 2
  fi
  printf -v "$__var" '%s' "$__line"
}

run_step() {
  local name="$1" rc; shift
  CURRENT_STEP="$name"; INSTALL_STARTED=1; ORBIT_SKIP=0
  log_step "$name"
  ANSWER_CAN_SKIP=1
  "$@"; rc=$?
  ANSWER_CAN_SKIP=0
  { exec 3<&-; } 2>/dev/null   # a step may return early with its answer file still open
  if ((rc == 0)); then
    STEP_RESULTS+=("${c_green}✓${c_reset} $name")
  elif [[ "$ORBIT_SKIP" == 1 ]]; then
    log_info "skipped $name"
    STEP_RESULTS+=("${c_gray}– $name (skipped)${c_reset}")
  else
    log_err "$name failed (continuing with the rest)"
    STEP_RESULTS+=("${c_red}✗${c_reset} $name")
  fi
  ORBIT_SKIP=0; CURRENT_STEP=""
  ((${#STEPS_TODO[@]})) && STEPS_TODO=("${STEPS_TODO[@]:1}")
  return 0
}

# ---------- bootstrap: make sure we are running from the repo ------------------
# Strip Windows line endings (CRLF) from orbit's own Linux files, in case they were
# edited or copied through Windows. Harmless when there are none.
fix_line_endings() {
  local root="$1" f
  for f in "$root"/zsh/zshrc "$root"/posh/*.json "$root"/windows/*.py "$root"/VERSION; do
    [[ -f "$f" ]] && grep -q $'\r' "$f" && sed -i 's/\r$//' "$f"
  done
  return 0
}

resolve_repo_dir() {
  local src="${BASH_SOURCE[0]:-}"
  if [[ -n "$src" && -f "$src" ]]; then
    local dir; dir="$(cd "$(dirname "$src")" && pwd)"
    if [[ -f "$dir/posh/orbit.omp.json" ]]; then
      # Started from the Windows drive (e.g. Downloads)? Copy into the Linux home and
      # re-run from there, so ~/.zshrc and the theme don't link back into /mnt/c.
      if [[ "$dir" == /mnt/* && -z "${ORBIT_NO_RELOCATE:-}" ]]; then
        local home_dir="$HOME/orbit"
        printf '%s\n' "${c_yellow}orbit is on the Windows drive; copying it to $home_dir…${c_reset}"
        mkdir -p "$home_dir"
        # -f: replace read-only files from an earlier copy (git objects are 0444).
        cp -RTf "$dir" "$home_dir" || { log_err "copy to $home_dir failed"; exit 1; }
        fix_line_endings "$home_dir"
        chmod +x "$home_dir/install.sh"
        term_restore; exec bash "$home_dir/install.sh" "$@"
      fi
      ORBIT_DIR="$dir"
      fix_line_endings "$ORBIT_DIR"
      return 0
    fi
  fi
  # Running via curl | bash: clone (or update) the repo, then re-run from it.
  if ! have git; then
    sudo apt-get update -qq && sudo apt-get install -y -qq git
  fi
  if [[ -d "$ORBIT_DIR/.git" ]]; then
    git -C "$ORBIT_DIR" pull --ff-only || true
  else
    if [[ "$ORBIT_REPO" == *YOUR_GITHUB_USERNAME* ]]; then
      log_err "ORBIT_REPO still has the placeholder YOUR_GITHUB_USERNAME."
      log_info "Run it with the repo you want to install from, for example:"
      log_info "  curl -fsSL https://raw.githubusercontent.com/<user>/orbit/main/install.sh | ORBIT_REPO=https://github.com/<user>/orbit.git bash"
      log_info "or replace YOUR_GITHUB_USERNAME in install.sh in your fork."
      exit 1
    fi
    git clone --depth 1 "$ORBIT_REPO" "$ORBIT_DIR" || { log_err "Could not clone $ORBIT_REPO"; exit 1; }
  fi
  term_restore; exec bash "$ORBIT_DIR/install.sh" "$@" </dev/tty
}

# ---------- environment detection ------------------------------------------------
detect_env() {
  IS_WSL=0
  grep -qi microsoft /proc/version 2>/dev/null && IS_WSL=1
  case "$(uname -m)" in
    x86_64)  ARCH_POSH=amd64; ARCH_CONDA=x86_64 ;;
    aarch64) ARCH_POSH=arm64; ARCH_CONDA=aarch64 ;;
    *) log_err "Unsupported CPU: $(uname -m)"; exit 1 ;;
  esac
  WIN_OK=0
  if [[ "$IS_WSL" == 1 && "${SKIP_WINDOWS:-0}" != 1 ]] && have powershell.exe && have wslpath; then
    WIN_OK=1
    WIN_LOCALAPPDATA="$(wslpath "$(win_ps '$env:LOCALAPPDATA')")"
    WIN_APPDATA="$(wslpath "$(win_ps '$env:APPDATA')")"
    WIN_TEMP="$(wslpath "$(win_ps '$env:TEMP')")"
  fi
  mkdir -p "$LOCAL_BIN" "$HOME/.config"
  export PATH="$LOCAL_BIN:$PATH"
}

# Run a PowerShell snippet on the Windows side and return stdout without CRs.
win_ps() { powershell.exe -NoProfile -NonInteractive -Command "$1" 2>/dev/null | tr -d '\r'; }

# Download with a visible progress bar (falls back to quiet mode when not on a terminal).
#   download <url> <dest> <label> [hint shown while downloading]
download() {
  local url="$1" dest="$2" label="$3" hint="${4:-}"
  log_info "downloading $label${hint:+ ($hint)}…"
  local -a opts=(-fL --retry 3 --retry-delay 2 --connect-timeout 20 -o "$dest")
  if [[ -t 2 ]]; then opts+=(--progress-bar); else opts+=(-sS); fi
  if ! curl "${opts[@]}" "$url"; then
    log_err "download failed: $url"
    log_info "check your internet/proxy, then re-run ./install.sh and pick this item again"
    return 1
  fi
  FLUSH_INPUT=1
  [[ -t 2 ]] && printf '\e[1A\e[K'   # tidy away the finished progress bar
  log_ok "downloaded $label ($(du -h "$dest" | cut -f1))"
}

# Run a silent command with a live spinner and elapsed time; show its output only on failure.
#   spin "<message>" <command> [args…]
spin() {
  local msg="$1"; shift
  local logf; logf="$(mktemp)"
  if [[ ! -t 1 ]]; then
    log_info "$msg…"
    "$@" >"$logf" 2>&1; local rc=$?
  else
    "$@" >"$logf" 2>&1 &
    local pid=$! i=0 start=$SECONDS frames='|/-\'
    SPIN_PID=$pid; SPIN_LOG=$logf   # so quit_installer can stop it
    while kill -0 "$pid" 2>/dev/null; do
      printf '\r    %s%s%s %s… %ss ' "$c_yellow" "${frames:$((i % 4)):1}" "$c_reset" "$msg" "$((SECONDS - start))"
      i=$((i + 1)); sleep 0.2
    done
    wait "$pid"; local rc=$?
    SPIN_PID=""; FLUSH_INPUT=1
    printf '\r\e[K'
  fi
  if ((rc != 0)); then
    log_err "$msg failed (exit $rc). Last lines:"
    tail -n 8 "$logf" | tr -d '\r' | sed 's/^/      /'
  fi
  rm -f "$logf"
  return "$rc"
}

# Symlink a repo file into place, backing up anything already there.
link_file() {
  local src="$1" dst="$2"
  mkdir -p "$(dirname "$dst")"
  if [[ -L "$dst" && "$(readlink -f "$dst")" == "$(readlink -f "$src")" ]]; then
    log_info "already linked: $dst"; return 0
  fi
  if [[ -e "$dst" || -L "$dst" ]]; then
    local bak; bak="$dst.bak.$(date +%Y%m%d%H%M%S)"
    mv "$dst" "$bak"; log_warn "backed up existing $dst -> $bak"
  fi
  ln -s "$src" "$dst"; log_ok "linked $dst"
}

# ---------- 1. base packages ---------------------------------------------------
install_base_packages() {
  local pkgs=(zsh git openssh-client curl wget unzip fontconfig ca-certificates build-essential python3)
  local missing=()
  for p in "${pkgs[@]}"; do dpkg -s "$p" >/dev/null 2>&1 || missing+=("$p"); done
  if ((${#missing[@]} == 0)); then log_ok "all base packages present"; return 0; fi
  log_info "installing: ${missing[*]}"
  sudo -v || return 1
  spin "updating package lists" sudo apt-get update -qq || return 1
  spin "installing ${#missing[@]} packages with apt" sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -qq "${missing[@]}"
}

# ---------- 2. zsh + plugins + shell config ----------------------------------------
install_zsh() {
  local plug_dir="$HOME/.local/share/zsh/plugins"
  mkdir -p "$plug_dir"
  local repo name
  for repo in zsh-users/zsh-autosuggestions zsh-users/zsh-syntax-highlighting; do
    name="${repo#*/}"
    if [[ -d "$plug_dir/$name/.git" ]]; then
      git -C "$plug_dir/$name" pull -q --ff-only && log_ok "updated $name"
    else
      git clone -q --depth 1 "https://github.com/$repo.git" "$plug_dir/$name" && log_ok "installed $name"
    fi
  done
  link_file "$ORBIT_DIR/zsh/zshrc" "$HOME/.zshrc"
  touch "$HOME/.zshrc.local"
  local zsh_path; zsh_path="$(command -v zsh)"
  if [[ "$(getent passwd "$USER" | cut -d: -f7)" != "$zsh_path" ]]; then
    sudo chsh -s "$zsh_path" "$USER" && log_ok "default shell set to zsh"
  else
    log_ok "zsh is already the default shell"
  fi
}

# ---------- 3. git ---------------------------------------------------------------
configure_git() {
  git config --global init.defaultBranch main
  git config --global pull.rebase false
  git config --global fetch.prune true
  git config --global core.autocrlf input
  git config --global core.editor "code --wait"
  git config --global color.ui auto

  # Reuse the Windows Git Credential Manager so pushes use your Windows login.
  local gcm="/mnt/c/Program Files/Git/mingw64/bin/git-credential-manager.exe"
  if [[ -x "$gcm" ]]; then
    git config --global credential.helper "$gcm"
    log_ok "using Windows Git Credential Manager"
  else
    log_info "Git for Windows not found; credential helper left unchanged"
  fi
  log_ok "git configured ($(git --version))"
}

# ---------- 3b. git accounts over SSH (interactive) ----------------------------
# Account 1 is the default identity (used everywhere). Every other account gets its
# own folder: repos under that folder commit with that account's name/email and
# push with that account's SSH key (via an SSH host alias + url.insteadOf).
#
# State is kept in ~/.config/git/accounts (one line per account):
#   label|name|email|host|alias|folder|keyfile|settings_url
ACCOUNTS_FILE="$HOME/.config/git/accounts"
ACCOUNTS_GITCONFIG_DIR="$HOME/.config/git/accounts.d"
SSH_BLOCK_START="# >>> orbit git accounts >>>"
SSH_BLOCK_END="# <<< orbit git accounts <<<"

# ask VAR "Prompt" "default" [validator]  -- loops until a valid, non-empty answer
ask() {
  local __var="$1" __prompt="$2" __def="${3:-}" __check="${4:-}" __ans
  while true; do
    if [[ -n "$__def" ]]; then
      printf '    %s [%s]: ' "$__prompt" "$__def"; read_answer __ans 3 || return 1
      __ans="${__ans:-$__def}"
    else
      printf '    %s: ' "$__prompt"; read_answer __ans 3 || return 1
    fi
    __ans="${__ans#"${__ans%%[![:space:]]*}"}"; __ans="${__ans%"${__ans##*[![:space:]]}"}"
    if [[ -z "$__ans" ]]; then log_err "this is required"; continue; fi
    if [[ -n "$__check" ]] && ! "$__check" "$__ans"; then continue; fi
    printf -v "$__var" '%s' "$__ans"
    return 0
  done
}
# ask_yes_no returns 0 yes, 1 no, 2 skip (callers that care check ORBIT_SKIP)
ask_yes_no() { local a; printf '    %s [y/N]: ' "$1"; read_answer a 3 || return; [[ "$a" =~ ^[Yy] ]]; }
pause_enter() { local a; printf '\n    %s>> %s%s' "$c_yellow" "$1" "$c_reset"; read_answer a 3; [[ "$ORBIT_SKIP" != 1 ]]; }

valid_count()    { [[ "$1" =~ ^[1-9]$ ]] || { log_err "enter a number from 1 to 9"; return 1; }; }
valid_label()    { [[ "$1" =~ ^[a-z0-9][a-z0-9_-]*$ ]] || { log_err "use lowercase letters, digits, - or _ (e.g. personal, work)"; return 1; }; }
valid_email()    { [[ "$1" =~ ^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$ ]] || { log_err "that doesn't look like an email"; return 1; }; }
valid_provider() { [[ "$1" =~ ^[1-4]$ ]] || { log_err "enter 1, 2, 3 or 4"; return 1; }; }
# Trim spaces and surrounding quotes; turn a pasted Windows path (C:\…) into /mnt/c/….
clean_path() {
  local p="$1"
  p="${p#"${p%%[![:space:]]*}"}"; p="${p%"${p##*[![:space:]]}"}"
  [[ "$p" == \"*\" || "$p" == \'*\' ]] && p="${p:1:${#p}-2}"
  if [[ "$p" =~ ^[A-Za-z]:[\\/] ]] && have wslpath; then p="$(wslpath -u "$p" 2>/dev/null || printf '%s' "$p")"; fi
  printf '%s' "${p%/}"
}
# shellcheck disable=SC2088  # literal "~/" is intended here
valid_folder()   { [[ "$1" == "~/"* || "$1" == /* ]] || { log_err "use an absolute path or one starting with ~/"; return 1; }; }

setup_git_accounts() {
  local tty_in="${TTY_IN:-/dev/tty}"
  if ! { exec 3<"$tty_in"; } 2>/dev/null; then
    log_warn "no terminal available for questions; skipped (run ./install.sh in a terminal)"
    return 0
  fi

  if [[ -s "$ACCOUNTS_FILE" ]]; then
    log_info "git accounts already set up:"
    local l e h f
    while IFS='|' read -r l _ e h _ f _; do
      log_info "  $l  <$e>  $h  ${f:-(default)}"
    done <"$ACCOUNTS_FILE"
    if ! ask_yes_no "Set them up again?"; then
      [[ "$ORBIT_SKIP" == 1 ]] && { exec 3<&-; return 1; }
      log_ok "keeping existing git accounts"; exec 3<&-; return 0
    fi
  fi

  mkdir -p "$HOME/.ssh" "$HOME/.config/git"
  chmod 700 "$HOME/.ssh"

  local count
  log_info "at any question: s skips git accounts, q or Ctrl+C quits (nothing is written until the last question)"
  ask count "How many git accounts do you want to log in with (SSH)?" "" valid_count || return 1
  local use_pass=0
  ask_yes_no "Protect the SSH keys with a passphrase? (recommended; asked once per boot)" && use_pass=1
  [[ "$ORBIT_SKIP" == 1 ]] && { exec 3<&-; return 1; }

  local -a rows=() extra_rules=()
  local -A seen_label=() seen_host=()
  local i label name email pchoice host alias folder key keytype settings default_label default_name
  default_name="$(git config --global user.name || true)"

  for ((i = 1; i <= count; i++)); do
    if ((i == 1)); then
      printf '\n    %sAccount 1 of %d%s (default: used for every repo outside the other accounts'"'"' folders)\n' "$c_yellow" "$count" "$c_reset"
    else
      printf '\n    %sAccount %d of %d%s\n' "$c_yellow" "$i" "$count" "$c_reset"
    fi

    case $i in 1) default_label=personal ;; 2) default_label=work ;; *) default_label="" ;; esac
    while true; do
      ask label "Label" "$default_label" valid_label || return 1
      [[ -z "${seen_label[$label]:-}" ]] && break
      log_err "label '$label' is already used"
    done
    seen_label[$label]=1

    printf '    Provider: 1) GitHub  2) GitLab  3) Azure DevOps  4) Bitbucket\n'
    ask pchoice "Provider" "1" valid_provider || return 1
    case $pchoice in
      1) host=github.com;        settings="https://github.com/settings/ssh/new" ;;
      2) host=gitlab.com;        settings="https://gitlab.com/-/user_settings/ssh_keys" ;;
      3) host=ssh.dev.azure.com; settings="https://dev.azure.com" ;;
      4) host=bitbucket.org;     settings="https://bitbucket.org/account/settings/ssh-keys/" ;;
    esac

    ask name  "Git name"  "$default_name" || return 1
    default_name="$name"
    ask email "Git email" "" valid_email || return 1

    if ((i == 1)); then
      folder=""
    else
      # shellcheck disable=SC2088
      ask folder "Folder for this account's repos" "~/$label" valid_folder || return 1
      folder="${folder/#\~/$HOME}"; folder="${folder%/}"   # created after the last question
      # More folders for this account, e.g. office repos on the Windows drive.
      local extra
      while true; do
        printf '    Another folder for %s repos, e.g. on the Windows drive (blank to skip): ' "$label"
        read_answer extra 3 || { [[ "$ORBIT_SKIP" == 1 ]] && return 1; break; }
        extra="$(clean_path "$extra")"
        [[ -z "$extra" ]] && break
        valid_folder "$extra" || continue
        extra="${extra/#\~/$HOME}"
        [[ -d "$extra" ]] || { log_err "folder not found: $extra"; continue; }
        extra_rules+=("$(realpath "$extra")|$label")
        log_ok "repos under $extra will use $label"
      done
    fi

    # The first account on a host uses the real host name; later ones get an alias.
    if [[ -z "${seen_host[$host]:-}" ]]; then
      alias="$host"; seen_host[$host]=1
    else
      alias="${host%%.*}-$label"
      [[ "$host" == ssh.dev.azure.com ]] && alias="azure-$label"
    fi

    # Azure DevOps has historically only accepted RSA keys; everything else gets ed25519.
    keytype=ed25519; [[ "$host" == ssh.dev.azure.com ]] && keytype=rsa
    key="$HOME/.ssh/id_${keytype}_${label}"
    rows+=("$label|$name|$email|$host|$alias|$folder|$key|$settings")
  done

  # ---- every question answered: only now create folders and keys, so s or q above changed nothing ----
  for row in "${rows[@]}"; do
    IFS='|' read -r label name email host alias folder key settings <<<"$row"
    [[ -n "$folder" ]] && mkdir -p "$folder"
    if [[ -f "$key" ]]; then log_info "reusing existing key $key"; continue; fi
    keytype=ed25519; [[ "$host" == ssh.dev.azure.com ]] && keytype=rsa
    local -a kg=(ssh-keygen -q -t "$keytype" -C "$email" -f "$key")
    [[ "$keytype" == rsa ]] && kg+=(-b 4096)
    if ((use_pass)); then "${kg[@]}" <&3 || return 1; else "${kg[@]}" -N "" || return 1; fi
    log_ok "created $key"
  done
  exec 3<&-   # questions done; reopened below for the "add your key" pauses

  # ---- keep folder rules added with `orbit account` (not the accounts' main folders) ----
  local acct_tool="$ORBIT_DIR/bin/orbit-account" r l f
  local -a keep_rules=()
  if [[ -s "$ACCOUNTS_FILE" ]]; then
    local -A old_main=()
    while IFS='|' read -r l _ _ _ _ f _; do [[ -n "$f" ]] && old_main["$f|$l"]=1; done <"$ACCOUNTS_FILE"
    while IFS= read -r r; do
      [[ -n "$r" && -z "${old_main[$r]:-}" ]] && keep_rules+=("$r")
    done < <(bash "$acct_tool" --dump 2>/dev/null)
  fi

  # ---- write state ----
  printf '%s\n' "${rows[@]}" >"$ACCOUNTS_FILE"

  # ---- ~/.ssh/config: replace our managed block ----
  local ssh_cfg="$HOME/.ssh/config"
  touch "$ssh_cfg"; chmod 600 "$ssh_cfg"
  awk -v s="$SSH_BLOCK_START" -v e="$SSH_BLOCK_END" '$0==s{skip=1} !skip{print} $0==e{skip=0}' "$ssh_cfg" >"$ssh_cfg.tmp"
  {
    printf '%s\n' "$SSH_BLOCK_START"
    local row
    for row in "${rows[@]}"; do
      IFS='|' read -r label name email host alias folder key settings <<<"$row"
      if [[ "$host" == github.com ]]; then
        # GitHub over port 443 works even on office networks that block port 22.
        printf 'Host %s\n  HostName ssh.github.com\n  Port 443\n  User git\n  IdentityFile %s\n  IdentitiesOnly yes\n  AddKeysToAgent yes\n\n' \
          "$alias" "$key"
      else
        printf 'Host %s\n  HostName %s\n  User git\n  IdentityFile %s\n  IdentitiesOnly yes\n  AddKeysToAgent yes\n\n' \
          "$alias" "$host" "$key"
      fi
    done
    printf '%s\n' "$SSH_BLOCK_END"
  } >>"$ssh_cfg.tmp"
  mv "$ssh_cfg.tmp" "$ssh_cfg"; chmod 600 "$ssh_cfg"
  log_ok "wrote SSH host entries to ~/.ssh/config"

  # ---- known_hosts, so the first connection doesn't stop to ask ----
  local kh="$HOME/.ssh/known_hosts" h
  touch "$kh"; chmod 600 "$kh"
  for h in "${!seen_host[@]}"; do
    if [[ "$h" == github.com ]]; then
      ssh-keygen -F "[ssh.github.com]:443" -f "$kh" >/dev/null 2>&1 \
        || ssh-keyscan -T 10 -p 443 -t ed25519,rsa ssh.github.com 2>/dev/null >>"$kh"
    else
      ssh-keygen -F "$h" -f "$kh" >/dev/null 2>&1 || ssh-keyscan -T 10 -t ed25519,rsa "$h" 2>/dev/null >>"$kh"
    fi
  done

  # ---- git identities ----
  # Fresh include files; the folder rules are rewritten below by bin/orbit-account.
  rm -rf "$ACCOUNTS_GITCONFIG_DIR"; mkdir -p "$ACCOUNTS_GITCONFIG_DIR"
  local -a folder_rules=()

  local first=1
  for row in "${rows[@]}"; do
    IFS='|' read -r label name email host alias folder key settings <<<"$row"
    if ((first)); then
      git config --global user.name "$name"
      git config --global user.email "$email"
      first=0
      continue
    fi
    local inc="$ACCOUNTS_GITCONFIG_DIR/$label.gitconfig"
    {
      printf '[user]\n  name = %s\n  email = %s\n' "$name" "$email"
      if [[ "$alias" != "$host" ]]; then
        printf '[url "git@%s:"]\n  insteadOf = git@%s:\n' "$alias" "$host"
        [[ "$host" != ssh.dev.azure.com ]] && printf '  insteadOf = https://%s/\n' "$host"
      fi
    } >"$inc"
    folder_rules+=("$folder|$label")
  done
  # Replace orbit's includeIf rules: main folders, extra folders, and rules kept
  # from `orbit account` (sorted so the deepest folder wins; unknown labels dropped).
  printf '%s\n' "${folder_rules[@]}" "${extra_rules[@]}" "${keep_rules[@]}" \
    | bash "$acct_tool" --restore || { log_err "could not write the folder rules"; return 1; }
  log_ok "git identities configured"
  bash "$acct_tool" --list | sed 's/^/  /'

  # ---- add each public key to its provider and test it ----
  { exec 3<"$tty_in"; } 2>/dev/null || true
  local skip_keys=0
  for row in "${rows[@]}"; do
    ((skip_keys)) && break
    IFS='|' read -r label name email host alias folder key settings <<<"$row"
    printf '\n    %s[%s]%s add this public key to %s (%s):\n\n' "$c_yellow" "$label" "$c_reset" "$host" "$email"
    printf '    %s\n\n' "$(cat "$key.pub")"
    [[ "$host" == ssh.dev.azure.com ]] && log_info "in Azure DevOps: User settings → SSH public keys → New key"
    if have clip.exe; then
      clip.exe <"$key.pub" && log_ok "copied to your Windows clipboard"
    fi
    if have explorer.exe; then
      explorer.exe "$settings" >/dev/null 2>&1 || true
      log_info "opened $settings in your browser (sign in to the $label account there)"
    else
      log_info "open: $settings"
    fi

    while true; do
      pause_enter "Press Enter once the key is added… (s to skip adding keys) " || {
        ORBIT_SKIP=0; log_warn "skipped adding the keys; add them later and test with: ssh -T git@<host>"; skip_keys=1; break; }
      local out
      out="$(ssh -T -o StrictHostKeyChecking=accept-new -o ConnectTimeout=10 "git@$alias" 2>&1 <&3)"
      # Each host says "you are in" differently; Azure DevOps accepts the key, then
      # refuses a shell ("shell request failed on channel 0"). A wrong key gets "Permission denied".
      if grep -qiE "successfully authenticated|welcome to gitlab|authenticated via|shell access is not supported|shell request failed on channel" <<<"$out"; then
        log_ok "$label: SSH login works ($(head -1 <<<"$out" | tr -d '\r'))"
        break
      fi
      log_err "$label: SSH login failed: $(head -1 <<<"$out" | tr -d '\r')"
      if ! ask_yes_no "Try again? (s to skip adding keys)"; then
        if [[ "$ORBIT_SKIP" == 1 ]]; then
          ORBIT_SKIP=0; log_warn "skipped adding the keys; add them later and test with: ssh -T git@<host>"; skip_keys=1
        else
          log_warn "$label: test skipped; check later with: ssh -T git@$alias"
        fi
        break
      fi
    done
  done
  exec 3<&-

  # ---- how to use it ----
  printf '\n'
  log_info "How your accounts are used:"
  for row in "${rows[@]}"; do
    IFS='|' read -r label name email host alias folder key settings <<<"$row"
    if [[ -z "$folder" ]]; then
      log_info "  $label: default everywhere  -> git clone git@$host:<owner>/<repo>.git"
    else
      log_info "  $label: repos under ${folder/#$HOME/\~}  -> cd ${folder/#$HOME/\~} && gclone git@$host:<owner>/<repo>.git"
    fi
  done
  log_info "  any other folder: cd into it and run  orbit account <label>  (orbit account --help)"
  return 0
}

# ---------- 4. oh-my-posh + theme -----------------------------------------------
install_oh_my_posh() {
  local url="https://github.com/JanDeDobbeleer/oh-my-posh/releases/latest/download/posh-linux-${ARCH_POSH}"
  if have oh-my-posh; then
    log_info "found $(oh-my-posh version); updating to latest"
  fi
  download "$url" "$LOCAL_BIN/oh-my-posh.tmp" "oh-my-posh" \
    && chmod +x "$LOCAL_BIN/oh-my-posh.tmp" \
    && mv "$LOCAL_BIN/oh-my-posh.tmp" "$LOCAL_BIN/oh-my-posh" \
    || return 1
  log_ok "oh-my-posh $(oh-my-posh version)"
  link_file "$ORBIT_DIR/posh/orbit.omp.json" "$HOME/.config/posh/orbit.omp.json"
}

# ---------- 5. Nerd Font (Linux + Windows) ------------------------------------
install_nerd_font() {
  local tmp; tmp="$(mktemp -d)"
  local zip="$tmp/$NERD_FONT.zip"
  download "https://github.com/ryanoasis/nerd-fonts/releases/latest/download/$NERD_FONT.zip" "$zip" \
    "$NERD_FONT_FACE" "about 130 MB, can take a few minutes" || return 1
  mkdir -p "$tmp/fonts"
  # Only the four main styles of the regular (non-Mono, non-Propo) family.
  unzip -q -o "$zip" "${NERD_FONT}NerdFont-Regular.ttf" "${NERD_FONT}NerdFont-Bold.ttf" \
    "${NERD_FONT}NerdFont-Italic.ttf" "${NERD_FONT}NerdFont-BoldItalic.ttf" -d "$tmp/fonts" || return 1

  # Linux side (for GUI apps under WSLg)
  local linux_dir="$HOME/.local/share/fonts/NerdFonts"
  mkdir -p "$linux_dir" && cp "$tmp"/fonts/*.ttf "$linux_dir/"
  spin "updating the Linux font cache" fc-cache -f "$linux_dir" && log_ok "installed $NERD_FONT_FACE for Linux"

  # Windows side (this is what Windows Terminal and VS Code actually use)
  if [[ "$WIN_OK" == 1 ]]; then
    local win_stage="$WIN_TEMP/orbit-fonts"
    rm -rf "$win_stage"; mkdir -p "$win_stage"
    cp "$tmp"/fonts/*.ttf "$win_stage/"
    cp "$ORBIT_DIR/windows/install_nerd_font.ps1" "$win_stage/"
    local ps_out; ps_out="$(mktemp)"
    spin "installing the font on Windows" bash -c 'powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$1" -SourceDir "$2" >"$3"' _ \
      "$(wslpath -w "$win_stage/install_nerd_font.ps1")" "$(wslpath -w "$win_stage")" "$ps_out" || return 1
    log_ok "$(tr -d '\r' <"$ps_out" | tail -1)"
    rm -f "$ps_out"
    rm -rf "$win_stage"
  else
    log_warn "not on WSL (or SKIP_WINDOWS=1): Windows font install skipped"
  fi
  rm -rf "$tmp"
}

# ---------- 6. Miniconda -------------------------------------------------------
install_miniconda() {
  local prefix="$HOME/miniconda3"
  if [[ -x "$prefix/bin/conda" ]]; then
    log_ok "Miniconda already installed ($("$prefix/bin/conda" --version))"
  else
    local inst; inst="$(mktemp --suffix=.sh)"
    download "https://repo.anaconda.com/miniconda/Miniconda3-latest-Linux-${ARCH_CONDA}.sh" "$inst" \
      "the Miniconda installer" "about 150 MB" || return 1
    spin "installing Miniconda into ~/miniconda3 (1-2 min)" bash "$inst" -b -u -p "$prefix" || return 1
    rm -f "$inst"
    log_ok "installed $("$prefix/bin/conda" --version)"
  fi
  # Accept the default-channel Terms of Service non-interactively (newer conda asks).
  log_info "accepting the conda channel terms and setting defaults…"
  "$prefix/bin/conda" tos accept --override-channels --channel https://repo.anaconda.com/pkgs/main >/dev/null 2>&1 || true
  "$prefix/bin/conda" tos accept --override-channels --channel https://repo.anaconda.com/pkgs/r >/dev/null 2>&1 || true
  # Don't auto-activate base, and let oh-my-posh show the env instead of "(env)".
  "$prefix/bin/conda" config --set auto_activate_base false
  "$prefix/bin/conda" config --set changeps1 false
  log_ok "conda configured (base not auto-activated)"
}

# ---------- 7. zoxide ----------------------------------------------------------
install_zoxide() {
  if have zoxide; then log_ok "zoxide already installed ($(zoxide --version))"; return 0; fi
  if ! curl -fsSL https://raw.githubusercontent.com/ajeetdsouza/zoxide/main/install.sh \
      | sh -s -- --bin-dir "$LOCAL_BIN" >/dev/null; then
    log_warn "official installer failed; falling back to apt (may be an older version)"
    sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -qq zoxide || return 1
  fi
  hash -r
  log_ok "installed $(zoxide --version)"
}

# ---------- GitHub CLI ------------------------------------------------------------
# gh from GitHub's own apt repo (Ubuntu's package is often far behind). Whether to log in
# is asked early (choose_github_login); the browser login runs at the end of the step.
GH_LOGIN_CMD="gh auth login --git-protocol ssh --skip-ssh-key"
GH_KEYRING=/etc/apt/keyrings/githubcli-archive-keyring.gpg
GH_LOGIN_WANTED=0

gh_logged_in() { have gh && gh auth token >/dev/null 2>&1; }
# The first git account on github.com, so the login can say which account to use.
github_account_label() { awk -F'|' '$4 == "github.com" { print $1; exit }' "$HOME/.config/git/accounts" 2>/dev/null; }

# Ask early, so the install runs unattended. GH_LOGIN=1 (or 0) answers without asking.
# Unattended runs (YES=1, COMPONENTS, no terminal) don't log in.
choose_github_login() {
  GH_LOGIN_WANTED=0
  if [[ -n "${GH_LOGIN:-}" ]]; then [[ "$GH_LOGIN" == 1 ]] && GH_LOGIN_WANTED=1; return 0; fi
  gh_logged_in && return 0
  if [[ -n "${COMPONENTS:-}" || "${YES:-0}" == 1 ]] || ! { exec 4<"${TTY_IN:-/dev/tty}"; } 2>/dev/null; then
    return 0
  fi
  printf '\n  %sGitHub CLI%s %s(pull requests, Actions runs and issues from the terminal)%s\n' "$c_yellow" "$c_reset" "$c_gray" "$c_reset"
  local ans rc
  while true; do
    printf '%s' "  Log in to GitHub with gh now? (opens your browser at the end) [Y/n; s skip · q quit]: "
    ANSWER_CAN_SKIP=1; read_answer ans 4; rc=$?; ANSWER_CAN_SKIP=0
    if ((rc == 2)); then skip_component github_cli; break; fi
    ((rc == 0)) || break
    case "${ans,,}" in
      ""|y|yes) GH_LOGIN_WANTED=1; break ;;
      n|no) break ;;
    esac
    log_err "answer y or n"
  done
  exec 4<&-
}

# One browser login (device code). Uses orbit's SSH setup and makes no new key.
# On WSL the browser opens through Windows. A failed login doesn't fail the step.
gh_login() {
  local label; label="$(github_account_label)"
  log_info "logging in to GitHub${label:+: sign in as your \"$label\" GitHub account}"
  local -a browser=()
  [[ "${WIN_OK:-0}" == 1 ]] && browser=(GH_BROWSER="rundll32.exe url.dll,FileProtocolHandler")
  env "${browser[@]}" gh auth login --hostname github.com --git-protocol ssh --skip-ssh-key --web \
    <"${TTY_IN:-/dev/tty}" || log_warn "the GitHub login didn't finish"
}

gh_login_status() {
  local user
  if gh auth token >/dev/null 2>&1; then
    user="$(gh config get -h github.com user 2>/dev/null)"
    log_ok "logged in to GitHub${user:+ as $user}"
  else
    log_info "log in once (opens your browser; uses your SSH setup, no new key):"
    log_info "  $GH_LOGIN_CMD"
  fi
}

install_github_cli() {
  if have gh; then
    log_ok "GitHub CLI already installed ($(gh --version | head -1))"
  else
    install_gh_package || return 1
  fi
  [[ "$GH_LOGIN_WANTED" == 1 ]] && ! gh_logged_in && gh_login
  gh_login_status
}

install_gh_package() {
  local key; key="$(mktemp)"
  download https://cli.github.com/packages/githubcli-archive-keyring.gpg "$key" "GitHub CLI signing key" \
    || { rm -f "$key"; return 1; }
  sudo install -d -m 755 /etc/apt/keyrings /etc/apt/sources.list.d \
    && sudo install -m 644 "$key" "$GH_KEYRING" \
    || { rm -f "$key"; log_err "could not add GitHub's signing key (needs sudo)"; return 1; }
  rm -f "$key"
  echo "deb [arch=$(dpkg --print-architecture) signed-by=$GH_KEYRING] https://cli.github.com/packages stable main" \
    | sudo tee /etc/apt/sources.list.d/github-cli.list >/dev/null || return 1
  spin "updating package lists" sudo apt-get update -qq || return 1
  spin "installing gh with apt" sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -qq gh \
    || { log_err "apt could not install gh"; log_info "re-run ./install.sh and pick $(component_number github_cli)"; return 1; }
  hash -r
  log_ok "installed $(gh --version | head -1)"
}

# ---------- 8. herdr -----------------------------------------------------------
install_herdr() {
  if have herdr; then log_ok "herdr already installed"; return 0; fi
  log_info "running the official herdr installer…"
  curl -fsSL --connect-timeout 20 https://herdr.dev/install.sh | sh || return 1
  hash -r
  have herdr && log_ok "installed herdr" || log_warn "herdr installed; open a new shell if it's not on PATH yet"
}

# ---------- 9. Claude Code -----------------------------------------------------
install_claude_code() {
  if have claude; then log_ok "Claude Code already installed ($(claude --version 2>/dev/null | head -1)); it auto-updates"; return 0; fi
  log_info "running the official Claude Code installer (downloads ~100 MB)…"
  curl -fsSL --connect-timeout 20 https://claude.ai/install.sh | bash || return 1
  log_ok "installed Claude Code (run 'claude' to sign in)"
}

# ---------- 9b. Claude skills (plugin packs) -------------------------------------
# Each pack is a Claude Code plugin from a GitHub marketplace; it installs whole.
# claude/skills_catalog.txt lists every skill per pack, grouped by category.
SKILL_PACK_KEYS=(superpowers mattpocock)
declare -A SKILL_PACK_NAME=([superpowers]="superpowers" [mattpocock]="Matt Pocock skills")
declare -A SKILL_PACK_TAG=([superpowers]="S" [mattpocock]="M")
declare -A SKILL_PACK_REPO=([superpowers]="obra/superpowers-marketplace" [mattpocock]="mattpocock/skills")
declare -A SKILL_PACK_PLUGIN=([superpowers]="superpowers@superpowers-marketplace" [mattpocock]="mattpocock-skills@mattpocock")
declare -A SKILL_PACK_HOME=([superpowers]="github.com/obra/superpowers" [mattpocock]="github.com/mattpocock/skills")
declare -A SKILL_PACKS_SELECTED=()

skill_count() { grep -c "^[^#|]*|$1|" "$ORBIT_DIR/claude/skills_catalog.txt" 2>/dev/null || echo 0; }

show_skills_catalog() {
  local f="$ORBIT_DIR/claude/skills_catalog.txt" cat pack skill desc last="" k legend=""
  [[ -f "$f" ]] || { log_warn "skills list not found ($f)"; return 0; }
  for k in "${SKILL_PACK_KEYS[@]}"; do
    legend+="  ${c_blue}[${SKILL_PACK_TAG[$k]}]${c_reset} ${SKILL_PACK_NAME[$k]}"
  done
  printf '\n  %sClaude skills, grouped by what they help with%s   %s\n' "$c_yellow" "$c_reset" "$legend"
  while IFS='|' read -r cat pack skill desc; do
    [[ -z "$cat" || "$cat" == \#* ]] && continue
    if [[ "$cat" != "$last" ]]; then printf '\n  %s%s%s\n' "$c_green" "$cat" "$c_reset"; last="$cat"; fi
    printf '    %s[%s]%s %-31s %s%s%s\n' "$c_blue" "${SKILL_PACK_TAG[$pack]:-?}" "$c_reset" "$skill" "$c_gray" "$desc" "$c_reset"
  done <"$f"
  printf '\n'
}

# The user typed s at an item's own question: drop it and show it as skipped.
skip_component() { unset 'SELECTED[$1]'; SKIPPED[$1]=1; ORBIT_SKIP=0; log_info "skipping ${COMPONENT_NAME[$1]:-$1}"; }

# Ask which packs to install (early, so the install runs unattended).
# SKILL_PACKS="superpowers,mattpocock" (or "none") answers without asking.
choose_skill_packs() {
  local k
  SKILL_PACKS_SELECTED=()
  if [[ -n "${SKILL_PACKS:-}" ]]; then
    [[ "$SKILL_PACKS" == none ]] && return 0
    for k in ${SKILL_PACKS//,/ }; do
      [[ -n "${SKILL_PACK_REPO[$k]:-}" ]] && SKILL_PACKS_SELECTED[$k]=1 || log_warn "unknown skill pack '$k' ignored"
    done
    return 0
  fi
  if [[ -n "${COMPONENTS:-}" || "${YES:-0}" == 1 ]] || ! { exec 4<"${TTY_IN:-/dev/tty}"; } 2>/dev/null; then
    for k in "${SKILL_PACK_KEYS[@]}"; do SKILL_PACKS_SELECTED[$k]=1; done
    return 0
  fi

  show_skills_catalog
  printf '  %sSkill packs%s %s(each pack installs all of its skills)%s\n' "$c_yellow" "$c_reset" "$c_gray" "$c_reset"
  local i=1 n=${#SKILL_PACK_KEYS[@]}
  for k in "${SKILL_PACK_KEYS[@]}"; do
    printf '   %s%2d)%s [%s] %-20s %2s skills   %s%s%s\n' "$c_blue" "$i" "$c_reset" "${SKILL_PACK_TAG[$k]}" \
      "${SKILL_PACK_NAME[$k]}" "$(skill_count "$k")" "$c_gray" "${SKILL_PACK_HOME[$k]}" "$c_reset"
    i=$((i + 1))
  done
  local ans tok ok rc
  while true; do
    printf '%s' "  Install which skill packs? (numbers like 1 2, all, or none; s skip · q quit): "
    ANSWER_CAN_SKIP=1; read_answer ans 4; rc=$?; ANSWER_CAN_SKIP=0
    if ((rc == 2)); then skip_component claude_skills; SKILL_PACKS_SELECTED=(); break; fi
    ((rc == 0)) || break
    ans="${ans//,/ }"
    [[ "$ans" =~ ^[[:space:]]*all[[:space:]]*$ ]] && ans="$(seq -s ' ' 1 "$n")"
    [[ "$ans" =~ ^[[:space:]]*none[[:space:]]*$ ]] && { SKILL_PACKS_SELECTED=(); break; }
    ok=1; SKILL_PACKS_SELECTED=()
    for tok in $ans; do
      if [[ "$tok" =~ ^[0-9]+$ ]] && ((tok >= 1 && tok <= n)); then
        SKILL_PACKS_SELECTED[${SKILL_PACK_KEYS[$((tok - 1))]}]=1
      else
        log_err "'$tok' isn't one of 1-$n"; ok=0; break
      fi
    done
    ((ok)) || continue
    ((${#SKILL_PACKS_SELECTED[@]})) || { log_err "type at least one number, all, or none"; continue; }
    break
  done
  exec 4<&-
}

install_claude_skills() {
  if ! have claude; then
    log_err "Claude Code isn't installed yet"
    log_info "re-run ./install.sh and pick $(component_number claude_code) $(component_number claude_skills)"
    return 1
  fi
  if ((${#SKILL_PACKS_SELECTED[@]} == 0)); then log_info "no skill packs picked; nothing to do"; return 0; fi
  local k name rc=0 installed
  installed="$(claude plugin list 2>/dev/null || true)"
  for k in "${SKILL_PACK_KEYS[@]}"; do
    [[ -n "${SKILL_PACKS_SELECTED[$k]:-}" ]] || continue
    name="${SKILL_PACK_NAME[$k]}"
    if grep -qF "${SKILL_PACK_PLUGIN[$k]}" <<<"$installed"; then
      log_ok "$name already installed (update with: claude plugin update ${SKILL_PACK_PLUGIN[$k]})"; continue
    fi
    spin "adding the $name marketplace (${SKILL_PACK_REPO[$k]})" \
      claude plugin marketplace add "${SKILL_PACK_REPO[$k]}" || { rc=1; continue; }
    spin "installing $name" claude plugin install "${SKILL_PACK_PLUGIN[$k]}" --scope user || { rc=1; continue; }
    log_ok "$name: $(skill_count "$k") skills installed"
  done
  if ((rc != 0)); then
    log_info "check your internet connection (GitHub must be reachable), then re-run ./install.sh and pick $(component_number claude_skills)"
    return 1
  fi
  log_info "start a new 'claude' session to load them; list them with: claude plugin list"
}

# ---------- 9c. Claude status line (themes) -------------------------------------
# claude/statusline.py draws Claude Code's bottom bar; the theme is kept in
# ~/.config/orbit/claude-statusline.conf, so switching later doesn't touch settings.json.
STATUSLINE_THEMES=(gruvbox boxed pills table gauge)
CLAUDE_THEME_SELECTED=""

statusline() { python3 "$ORBIT_DIR/claude/statusline.py" "$@"; }

# Ask which theme (early, so the install runs unattended). CLAUDE_THEME answers it.
# Unattended with no answer: keep the theme already chosen, else gruvbox.
choose_claude_theme() {
  local n=${#STATUSLINE_THEMES[@]} ans t
  CLAUDE_THEME_SELECTED=""
  if [[ -n "${CLAUDE_THEME:-}" ]]; then
    for t in "${STATUSLINE_THEMES[@]}"; do [[ "$CLAUDE_THEME" == "$t" ]] && CLAUDE_THEME_SELECTED="$t"; done
    [[ "$CLAUDE_THEME" =~ ^[0-9]+$ ]] && ((10#$CLAUDE_THEME >= 1 && 10#$CLAUDE_THEME <= n)) \
      && CLAUDE_THEME_SELECTED="${STATUSLINE_THEMES[$((10#$CLAUDE_THEME - 1))]}"
    [[ -n "$CLAUDE_THEME_SELECTED" ]] || log_warn "unknown CLAUDE_THEME '$CLAUDE_THEME' ignored"
    return 0
  fi
  if [[ -n "${COMPONENTS:-}" || "${YES:-0}" == 1 ]] || ! { exec 4<"${TTY_IN:-/dev/tty}"; } 2>/dev/null; then
    return 0
  fi
  printf '\n  %sClaude status line%s %s(the bar under Claude Code; sample numbers)%s\n\n' "$c_yellow" "$c_reset" "$c_gray" "$c_reset"
  statusline --list
  local rc
  while true; do
    printf '%s' "  Which one? (1-$n; s skip · q quit): "
    ANSWER_CAN_SKIP=1; read_answer ans 4; rc=$?; ANSWER_CAN_SKIP=0
    if ((rc == 2)); then skip_component claude_statusline; break; fi
    ((rc == 0)) || break
    ans="${ans//[[:space:]]/}"
    if [[ "$ans" =~ ^[0-9]+$ ]] && ((10#$ans >= 1 && 10#$ans <= n)); then   # 10#: "08" isn't octal
      CLAUDE_THEME_SELECTED="${STATUSLINE_THEMES[$((10#$ans - 1))]}"; break
    fi
    log_err "'$ans' isn't one of 1-$n"
  done
  exec 4<&-
}

install_claude_statusline() {
  if ! have claude; then
    log_err "Claude Code isn't installed yet"
    log_info "re-run ./install.sh and pick $(component_number claude_code) $(component_number claude_statusline)"
    return 1
  fi
  local conf="${XDG_CONFIG_HOME:-$HOME/.config}/orbit/claude-statusline.conf" theme="$CLAUDE_THEME_SELECTED"
  if [[ -z "$theme" ]]; then
    [[ -f "$conf" ]] && theme="$(statusline --current 2>/dev/null)"
    [[ -n "$theme" ]] || theme=gruvbox
  fi
  statusline --set "$theme" >/dev/null || return 1
  statusline --install 2>&1 | while IFS= read -r line; do log_info "$line"; done
  statusline --check || { log_err "could not set the status line in ~/.claude/settings.json"; return 1; }
  log_ok "Claude status line: $theme (switch any time: orbit claude-theme)"
  log_info "costs show in $(statusline --get currency); to change it set currency= and usd_rate= in $conf"
}

# ---------- 10. VS Code (Windows) ----------------------------------------------
# Print the path of the Windows VS Code CLI (usable from WSL), or nothing if not installed.
find_vscode() {
  local c
  for c in "${WIN_LOCALAPPDATA:-/nonexistent}/Programs/Microsoft VS Code/bin/code" \
           "/mnt/c/Program Files/Microsoft VS Code/bin/code"; do
    [[ -x "$c" ]] && { printf '%s' "$c"; return 0; }
  done
  return 1
}

# VS Code must be installed on Windows (not inside WSL). Microsoft's guide:
# https://learn.microsoft.com/windows/wsl/tutorials/wsl-vscode
check_vscode_first() {
  [[ "$WIN_OK" == 1 ]] || return 0
  find_vscode >/dev/null && { log_ok "VS Code found on Windows"; return 0; }
  printf '\n%s' "$c_yellow"
  cat <<'BOX'
  ┌─ Before you start: install VS Code on Windows ─────────────────────┐
  │  VS Code isn't installed on Windows yet. Install it on Windows      │
  │  (not inside WSL), as Microsoft's WSL guide recommends:             │
  │                                                                     │
  │   1. Download the Windows installer:                                │
  │        https://code.visualstudio.com/download                       │
  │   2. During setup, at "Select Additional Tasks", tick  Add to PATH  │
  │   3. Finish the install, then run  ./install.sh  again              │
  │                                                                     │
  │  Or continue now and orbit will try to install it with winget.      │
  └─────────────────────────────────────────────────────────────────────┘
BOX
  printf '%s' "$c_reset"
  if ! { exec 4<"${TTY_IN:-/dev/tty}"; } 2>/dev/null; then
    log_warn "continuing; orbit will try winget for VS Code"; return 0
  fi
  local ans
  while true; do
    printf '%s' "  [i] install VS Code first (opens the download page and exits)   [c] continue anyway   [q] quit: "
    read_answer ans 4 || break
    case "$ans" in
      [Ii]*)
        have explorer.exe && explorer.exe "https://code.visualstudio.com/download" >/dev/null 2>&1 || true
        printf '\n  Opened the download page. After installing VS Code (with "Add to PATH"), run:\n'
        printf '    %scd ~/orbit && ./install.sh%s\n\n' "$c_green" "$c_reset"
        exec 4<&-; exit 0 ;;
      [Cc]*) break ;;
      *) log_err "type i or c" ;;
    esac
  done
  exec 4<&-
}

install_vscode() {
  if [[ "$WIN_OK" != 1 ]]; then log_warn "not on WSL (or SKIP_WINDOWS=1): skipping VS Code"; return 0; fi
  local code_bin; code_bin="$(find_vscode || true)"
  if [[ -z "$code_bin" ]]; then
    local wg='winget install -e --id Microsoft.VisualStudioCode --source winget --scope user --silent --accept-source-agreements --accept-package-agreements'
    if ! spin "installing VS Code with winget (1-3 min)" powershell.exe -NoProfile -NonInteractive -Command "$wg"; then
      # Most failures are a broken/out-of-date winget source list; refresh it and try once more.
      spin "refreshing winget sources" powershell.exe -NoProfile -NonInteractive -Command 'winget source update' || true
      spin "retrying VS Code install" powershell.exe -NoProfile -NonInteractive -Command "$wg" || true
    fi
    code_bin="$(find_vscode || true)"
    if [[ -z "$code_bin" ]]; then
      log_err "VS Code could not be installed with winget"
      log_info "fix winget: open PowerShell as Administrator and run:"
      log_info "    winget source reset --force; winget source update"
      log_info "or install it from https://code.visualstudio.com/download (tick \"Add to PATH\" during setup)"
      log_info "then re-run ./install.sh and pick 6 7"
      return 1
    fi
    log_ok "installed VS Code"
  else
    log_ok "VS Code already installed"
  fi
  local ext
  for ext in ms-vscode-remote.remote-wsl ms-python.python ms-toolsai.jupyter; do
    spin "adding VS Code extension $ext" "$code_bin" --install-extension "$ext" --force && log_ok "extension $ext" || log_warn "could not install $ext"
  done
  log_info "open a WSL folder in VS Code with:  code .   (the first run installs the VS Code Server in WSL)"
}

# ---------- 11. Windows Terminal + VS Code font/colours ------------------------
configure_windows_apps() {
  if [[ "$WIN_OK" != 1 ]]; then log_warn "not on WSL (or SKIP_WINDOWS=1): skipping"; return 0; fi
  local args=(--font "$NERD_FONT_FACE" --localappdata "$WIN_LOCALAPPDATA" --appdata "$WIN_APPDATA")
  [[ "${SKIP_TERMINAL_THEME:-0}" == 1 ]] && args+=(--no-theme)
  python3 "$ORBIT_DIR/windows/configure_windows_apps.py" "${args[@]}"
}

# ---------- component menu -------------------------------------------------------
# Order matters: each item comes after the things it needs.
#   git -> git_accounts (needs git; asks its questions early so the rest runs unattended)
#   nerd_font -> oh_my_posh (icons) ; nerd_font + vscode -> windows_apps (sets both to the font)
#   claude_code -> claude_skills, claude_statusline (both change Claude Code)
#   github_cli last: needs only git (always first); last keeps items 1-13 numbered as before
COMPONENT_KEYS=(git git_accounts zsh nerd_font oh_my_posh vscode windows_apps miniconda zoxide herdr claude_code claude_skills claude_statusline github_cli)
declare -A COMPONENT_NAME=(
  [zsh]="zsh"                 [git]="Git"                  [git_accounts]="Git accounts (SSH)"
  [oh_my_posh]="oh-my-posh"   [nerd_font]="Nerd Font"      [miniconda]="Miniconda"
  [zoxide]="zoxide"           [herdr]="herdr"              [claude_code]="Claude Code"
  [vscode]="VS Code"          [windows_apps]="Terminal look"  [claude_skills]="Claude skills"
  [claude_statusline]="Claude status line"  [github_cli]="GitHub CLI"
)
declare -A COMPONENT_DESC=(
  [zsh]="Zsh as your default shell, with autosuggestions and syntax highlighting"
  [git]="Git defaults (main branch, auto-prune, VS Code as editor)"
  [git_accounts]="Log in to one or more git accounts over SSH (asks you questions)"
  [oh_my_posh]="Your custom Gruvbox prompt theme"
  [nerd_font]="JetBrainsMono Nerd Font on Windows and Linux (prompt icons)"
  [miniconda]="Python + conda environments in ~/miniconda3"
  [zoxide]="Smarter cd: jump to folders with  z <name>"
  [herdr]="Terminal multiplexer for running AI coding agents"
  [claude_code]="Anthropic's coding agent for the terminal"
  [claude_skills]="Skill packs for Claude Code: superpowers, Matt Pocock (you pick)"
  [claude_statusline]="5 designs for Claude Code's bottom bar: model, context, cost, limits (you pick)"
  [github_cli]="gh: pull requests, Actions runs and issues from the terminal"
  [vscode]="VS Code on Windows + WSL, Python and Jupyter extensions"
  [windows_apps]="Set Windows Terminal + VS Code to the Nerd Font and Gruvbox colours"
)
declare -A COMPONENT_FN=(
  [zsh]=install_zsh                 [git]=configure_git              [git_accounts]=setup_git_accounts
  [oh_my_posh]=install_oh_my_posh   [nerd_font]=install_nerd_font    [miniconda]=install_miniconda
  [zoxide]=install_zoxide           [herdr]=install_herdr            [claude_code]=install_claude_code
  [vscode]=install_vscode           [windows_apps]=configure_windows_apps
  [claude_skills]=install_claude_skills
  [claude_statusline]=install_claude_statusline
  [github_cli]=install_github_cli
)
declare -A COMPONENT_WINDOWS_ONLY=([vscode]=1 [windows_apps]=1)
declare -A SELECTED=()

print_logo() {
  local o=$'\e[38;2;254;128;25m' y=$'\e[38;2;250;189;47m' g=$'\e[38;2;184;187;38m'
  local d=$'\e[38;2;146;131;116m' p=$'\e[38;2;80;73;69m' f=$'\e[38;2;235;219;178m' r="$c_reset"
  local -a mark=(
    "${d}      ·       ✦      ${r}"
    "${d}   ·  ${p}╭─────╮${d}        ${r}"
    "${o} ╭────${p}┤${g} ❯ ${y}_ ${p}├${o}─────${y}●${r}  "
    "${o} ╰────${p}┤     ├${o}─────╯${r}  "
    "${d}   ✦  ${p}╰─────╯${d}   ·    ${r}"
    "                     "
  )
  local -a word=(
    " ██████╗ ██████╗ ██████╗ ██╗████████╗"
    "██╔═══██╗██╔══██╗██╔══██╗██║╚══██╔══╝"
    "██║   ██║██████╔╝██████╔╝██║   ██║   "
    "██║   ██║██╔══██╗██╔══██╗██║   ██║   "
    "╚██████╔╝██║  ██║██████╔╝██║   ██║   "
    " ╚═════╝ ╚═╝  ╚═╝╚═════╝ ╚═╝   ╚═╝   "
  )
  local -a shade=("$o" "$o" "$o" "$y" "$y" "$d")
  local i
  printf '\n'
  for i in "${!word[@]}"; do
    printf '  %s %s%s%s\n' "${mark[$i]}" "${shade[$i]}" "${word[$i]}" "$r"
  done
  local ver; ver="$(cat "$ORBIT_DIR/VERSION" 2>/dev/null || echo dev)"
  printf '  %s%22s%s%s\n\n' "$d" "" "${f}wsl dev setup ${o}v${ver}${d}  ·  shell · prompt · python · git · ai tools" "$r"
}

show_intro() {
  print_logo
  cat <<EOF
  Sets up this WSL machine as a ready-to-use AI/dev workstation:
  shell, prompt, fonts, Python, git accounts, editors and AI tools.
  Everything is safe to re-run; existing configs are backed up first.

  It can install the following ${c_gray}(base packages like curl and unzip are always installed)${c_reset}:

EOF
  local i=1 key note
  for key in "${COMPONENT_KEYS[@]}"; do
    note=""
    if [[ -n "${COMPONENT_WINDOWS_ONLY[$key]:-}" && "$WIN_OK" != 1 ]]; then
      note=" ${c_gray}(Windows side; will be skipped: not on WSL)${c_reset}"
    fi
    printf '   %s%2d)%s %-19s %s%s%s%s\n' "$c_blue" "$i" "$c_reset" "${COMPONENT_NAME[$key]}" \
      "$c_gray" "${COMPONENT_DESC[$key]}" "$c_reset" "$note"
    i=$((i + 1))
  done
  printf '\n'
}

# Parse "1 3 5", "1,3,5", "2-6" or "all" into SELECTED. Returns 1 on invalid input.
parse_selection() {
  local input="${1//,/ }" tok a b n total=${#COMPONENT_KEYS[@]}
  declare -A picked=()
  [[ "$input" =~ ^[[:space:]]*all[[:space:]]*$ ]] && input="1-$total"
  for tok in $input; do
    if [[ "$tok" =~ ^([0-9]+)-([0-9]+)$ ]]; then
      a=${BASH_REMATCH[1]}; b=${BASH_REMATCH[2]}
      ((a >= 1 && b <= total && a <= b)) || { log_err "'$tok' is out of range (1-$total)"; return 1; }
      for ((n = a; n <= b; n++)); do picked[$n]=1; done
    elif [[ "$tok" =~ ^[0-9]+$ ]]; then
      ((tok >= 1 && tok <= total)) || { log_err "'$tok' is out of range (1-$total)"; return 1; }
      picked[$tok]=1
    else
      log_err "'$tok' isn't a number"; return 1
    fi
  done
  ((${#picked[@]})) || { log_err "pick at least one number"; return 1; }
  SELECTED=()
  for n in "${!picked[@]}"; do SELECTED[${COMPONENT_KEYS[$((n - 1))]}]=1; done
  return 0
}

component_number() { local i; for i in "${!COMPONENT_KEYS[@]}"; do [[ "${COMPONENT_KEYS[$i]}" == "$1" ]] && echo $((i + 1)); done; }

select_all() { local k; for k in "${COMPONENT_KEYS[@]}"; do SELECTED[$k]=1; done; }

choose_components() {
  # Non-interactive overrides
  if [[ -n "${COMPONENTS:-}" ]]; then
    local k
    for k in ${COMPONENTS//,/ }; do
      [[ -n "${COMPONENT_FN[$k]:-}" ]] && SELECTED[$k]=1 || log_warn "unknown component '$k' ignored"
    done
    log_info "installing from COMPONENTS: ${!SELECTED[*]}"; return 0
  fi
  if [[ "${YES:-0}" == 1 ]]; then select_all; return 0; fi
  if ! { exec 4<"${TTY_IN:-/dev/tty}"; } 2>/dev/null; then
    log_warn "no terminal to ask questions; installing everything"; select_all; return 0
  fi

  local ans
  while true; do
    printf '%s' "  Do you want to install everything in this list? [y/n, q or Ctrl+C to quit]: "
    read_answer ans 4 || { select_all; break; }
    case "$ans" in
      [Yy]|[Yy][Ee][Ss]) select_all; break ;;
      [Nn]|[Nn][Oo])
        while true; do
          printf '\n  Type the numbers you want, separated by spaces or commas (ranges like 2-5 work).\n'
          printf '%s' "  Install: "; read_answer ans 4 || return 1
          parse_selection "$ans" || continue
          printf '\n  You picked:\n'
          local k
          for k in "${COMPONENT_KEYS[@]}"; do
            [[ -n "${SELECTED[$k]:-}" ]] && printf '   %s✓%s %s\n' "$c_green" "$c_reset" "${COMPONENT_NAME[$k]}"
          done
          local nf; nf="$(component_number nerd_font)"
          [[ -n "${SELECTED[oh_my_posh]:-}" && -z "${SELECTED[nerd_font]:-}" ]] \
            && log_warn "oh-my-posh needs a Nerd Font for its icons; add $nf unless you already have one"
          [[ -n "${SELECTED[windows_apps]:-}" && -z "${SELECTED[nerd_font]:-}" ]] \
            && log_warn "'Terminal look' points the terminal at the Nerd Font; add $nf unless it's already installed"
          [[ -n "${SELECTED[claude_skills]:-}" && -z "${SELECTED[claude_code]:-}" ]] && ! have claude \
            && log_warn "Claude skills need Claude Code; add $(component_number claude_code)"
          [[ -n "${SELECTED[claude_statusline]:-}" && -z "${SELECTED[claude_code]:-}" ]] && ! have claude \
            && log_warn "the Claude status line needs Claude Code; add $(component_number claude_code)"
          printf '%s' "  Install these? [Y/n, q to quit]: "; read_answer ans 4 || break
          [[ "$ans" =~ ^[Nn] ]] && continue
          break
        done
        break ;;
      *) log_err "please answer y, n or q" ;;
    esac
  done
  exec 4<&-
}

# ---------- main ---------------------------------------------------------------
main() {
  resolve_repo_dir "$@"   # may re-launch from ~/orbit, so set up the terminal after it
  term_setup
  detect_env
  show_intro
  check_vscode_first
  choose_components
  [[ -n "${SELECTED[claude_skills]:-}" ]] && choose_skill_packs
  [[ -n "${SELECTED[claude_statusline]:-}" ]] && choose_claude_theme
  [[ -n "${SELECTED[github_cli]:-}" ]] && choose_github_login
  printf '\n%s\n' "${c_yellow}Setting up from $ORBIT_DIR (WSL: $IS_WSL, Windows steps: $WIN_OK)${c_reset}"
  sudo -v || { log_err "sudo is required"; exit 1; }

  local key
  STEPS_TODO=("Base packages")
  for key in "${COMPONENT_KEYS[@]}"; do [[ -n "${SELECTED[$key]:-}" ]] && STEPS_TODO+=("${COMPONENT_NAME[$key]}"); done
  run_step "Base packages" install_base_packages
  for key in "${COMPONENT_KEYS[@]}"; do
    if [[ -n "${SELECTED[$key]:-}" ]]; then
      run_step "${COMPONENT_NAME[$key]}" "${COMPONENT_FN[$key]}"
    elif [[ -n "${SKIPPED[$key]:-}" ]]; then
      STEP_RESULTS+=("${c_gray}– ${COMPONENT_NAME[$key]} (skipped)${c_reset}")
    else
      STEP_RESULTS+=("${c_gray}– ${COMPONENT_NAME[$key]} (not selected)${c_reset}")
    fi
  done

  printf '\n%sSummary%s\n' "$c_blue" "$c_reset"
  printf '  %s\n' "${STEP_RESULTS[@]}"
  printf '\n%sDone.%s\n' "$c_green" "$c_reset"
  printf '  %sRe-run ./install.sh any time to add the things you skipped.%s\n' "$c_gray" "$c_reset"
  printf '  %sCheck the setup any time with:%s orbit doctor\n' "$c_gray" "$c_reset"
  reload_shell
}

# Replace the installer with a fresh login zsh, so this terminal picks up the new
# shell, prompt and PATH without being reopened. Other open shells (other tabs,
# herdr panes) get a "type orbit --reload" notice from zshrc on their next prompt.
# ORBIT_NO_RELOAD=1 skips it (the Windows launcher sets it).
reload_shell() {
  local zsh_bin
  if [[ "${ORBIT_NO_RELOAD:-0}" == 1 || ! -t 0 || ! -t 1 ]] || ! zsh_bin="$(command -v zsh)"; then
    printf '  Open a new terminal (or type %sorbit --reload%s in open ones) to load the changes.\n' "$c_green" "$c_reset"
    return 0
  fi
  printf '\n%sReloading your shell with the new setup…%s\n' "$c_yellow" "$c_reset"
  printf '  %sOther open tabs and herdr panes: type%s orbit --reload %sthere. New fonts may need Windows Terminal restarted.%s\n' \
    "$c_gray" "$c_reset" "$c_gray" "$c_reset"
  term_restore; exec "$zsh_bin" -l
}

[[ -n "${INSTALL_SH_NO_MAIN:-}" ]] || main "$@"
