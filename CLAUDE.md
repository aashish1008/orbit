# orbit

orbit is a one-command WSL dev setup: a single Bash installer (`install.sh`)
that sets up zsh, an oh-my-posh prompt, a Nerd Font, git accounts over SSH,
Miniconda, zoxide, herdr, Claude Code and VS Code integration on a fresh
WSL 2 / Ubuntu machine. It is published as a public repo, so **everything in
it must work for any user**: no personal names, usernames, emails, company
names or machine paths. Use the placeholders `YOUR_GITHUB_USERNAME` and
`<windows-user>`.

**Before changing anything, read this file, then the part of `install.sh`
you are touching.** The README is user documentation; this file is for
whoever edits the repo.

# Repo map

```
install.sh                         the installer (all logic lives here)
zsh/zshrc                          linked to ~/.zshrc; aliases, gclone/gwho/gaccounts, ssh-agent,
                                   the `orbit` command (`orbit`, `orbit --reload`, `orbit account`, `orbit doctor`,
                                   `orbit claude-theme`, `orbit --help`)
bin/orbit-account                  folder → git account rules (includeIf); used by `orbit account` and install.sh
bin/orbit-doctor                   `orbit doctor`: read-only checks; ✗ = broken (exit 1), ! = warning, each with a fix
tests/run_tests.sh                 the test suite (temp HOMEs only); run locally and in CI
.github/workflows/checks.yml       GitHub Actions: installs zsh, shellcheck, oh-my-posh and runs the tests
posh/orbit.omp.json                oh-my-posh theme, linked to ~/.config/posh/orbit.omp.json
windows/install_nerd_font.ps1      per-user font install on Windows (no admin)
windows/configure_windows_apps.py  edits Windows Terminal + VS Code settings.json (JSONC-safe)
claude/skills_catalog.txt          Claude skills offered by the claude_skills component (category|pack|skill|desc)
claude/statusline.py               Claude Code status line: 5 themes, --list/--names/--set/--install/--check/--current/--get;
                                   conf in ~/.config/orbit (read it with --current/--get, never sed); cache in ~/.cache/orbit
windows/install_from_windows.ps1   launcher target: copies the repo into WSL ~/orbit, runs install.sh
Install-Orbit.cmd                  double-click launcher for Windows
assets/                            logo SVGs (text converted to paths) and social preview PNG
README.md                          user guide
CHANGELOG.md, VERSION, LICENSE     release info (MIT)
.gitattributes                     LF for everything; CRLF only for *.cmd and *.ps1
```

# How install.sh is built

The flow in `main()` is: `resolve_repo_dir` → `detect_env` → `show_intro` →
`check_vscode_first` → `choose_components` → `run_step "Base packages"` → one
`run_step` per selected component → summary → `reload_shell` (`exec zsh -l` when
there's a terminal, unless `ORBIT_NO_RELOAD=1`; nothing may run after it).

## Components

Every installable item is a **component**, defined in four places that must
stay in sync:

| Place | Purpose |
|---|---|
| `COMPONENT_KEYS=(…)` | the menu order **and** the install order |
| `COMPONENT_NAME[key]` | short name shown in the menu and summary |
| `COMPONENT_DESC[key]` | one-line description in the menu |
| `COMPONENT_FN[key]` | the function that installs it |

Optional: `COMPONENT_WINDOWS_ONLY[key]=1` for items that only make sense on
WSL (they show "will be skipped: not on WSL").

**Order matters.** Each component comes after the ones it depends on. The
current order and the reasons:

```
git → git_accounts → zsh → nerd_font → oh_my_posh → vscode → windows_apps → miniconda → zoxide → herdr → claude_code → claude_skills → claude_statusline → github_cli
```

- `git_accounts` needs git and asks its questions early, so the rest runs unattended.
- `oh_my_posh` needs the font for icons.
- `windows_apps` sets Windows Terminal **and** VS Code to the font, so it needs `nerd_font` and `vscode`.
- `claude_skills` installs Claude Code plugins, and `claude_statusline` sets Claude Code's status line, so both need `claude_code`.
- `github_cli` needs only git; it is last so items 1–13 keep their numbers.

### Adding or reordering a component

1. Write `install_<thing>()`. It returns 0 on success, non-zero on failure.
2. Add the key to all four maps above, in the right dependency position.
3. Add a soft warning in `choose_components` if it depends on another
   component. Use `component_number <key>` for menu numbers; never hard-code numbers.
4. Update the README tables: "What you get", "Options" (the `COMPONENTS` key
   list), and any troubleshooting row that says "pick N".
5. Add it to `CHANGELOG.md`.
6. If it can break silently, add a check to `bin/orbit-doctor`.

Menu numbers are derived from position, so **reordering changes the numbers
users type**. Grep the README for `pick` and fix every reference.

## Rules every step follows

- **Idempotent.** Re-running must be safe. Check before installing
  (`have tool`, `[[ -x path ]]`), and say "already installed" with `log_ok`.
- **Never stop the whole run.** `run_step` catches a failing step, marks it ✗
  and continues. A step should `return 1` with a `log_err` that says **what to
  do next**, never `exit`.
- **Never look frozen.**
  - Large downloads go through `download <url> <dest> <label> [hint]`, which shows a progress bar, retries 3 times and times out after 20 seconds without a connection.
  - Silent commands that take more than about 2 seconds go through `spin "<message>" <cmd…>`, which shows a spinner and a timer, and prints the last lines of output if the command fails.
  - Never call `curl -fsSL` for a large file, and never hide a slow command behind `>/dev/null`.
- **Use the log helpers** for all output, so it stays aligned: `log_step`,
  `log_info`, `log_ok`, `log_warn`, `log_err`. Gruvbox colours come from the
  `c_*` variables.
- **Back up, then link.** Config files go in with `link_file <repo-file> <target>`,
  which backs up existing files as `*.bak.<timestamp>`. Never overwrite a
  user file without a backup. `windows/configure_windows_apps.py` does the
  same for settings.json.
- **Prompts must be visible and validated.** Read answers from the terminal
  fd (`3` in git accounts, `4` in menus, opened from `${TTY_IN:-/dev/tty}`)
  with `read_answer VAR FD`, never `read -r -u` directly: it gives every
  question Ctrl+C / Ctrl+Q / `q` to quit (herdr keeps Ctrl+Q, so hints say
  Ctrl+C), line editing (Backspace, Ctrl+U, Ctrl+W) and, where `ANSWER_CAN_SKIP=1` (inside
  `run_step` and item choosers), `s` to skip (returns 2, sets `ORBIT_SKIP`).
  Print the prompt with `printf` (not `read -p`), and loop until the input
  is valid (`ask … <validator>`). Required answers can't be blank. Ask every
  question of a step before writing anything, so skip and quit change nothing.
- **Windows interop goes through WSL.** Use `powershell.exe`, `winget`,
  `clip.exe`, `explorer.exe` and `wslpath`. Guard every Windows step with
  `[[ "$WIN_OK" == 1 ]]`, so `SKIP_WINDOWS=1` and non-WSL Linux still work.
- **VS Code is installed on Windows, never inside WSL** (Microsoft's
  guidance). Find it with `find_vscode`; don't hard-code paths elsewhere.
- **No `cmd | grep -q` under `pipefail`.** `grep -q` exits at the first
  match, the writer can die of SIGPIPE, and the pipeline then counts as
  failed at random. Use `grep -q PATTERN <<<"$(cmd)"` instead.
- **Doctor checks.** When a component adds something that can silently break
  (a link, a key, a config entry), add a check with a `fix` line to
  `bin/orbit-doctor`.
- **The repo lives in `~/orbit`.** If started from `/mnt/*`, `resolve_repo_dir`
  copies the repo to `~/orbit` and re-executes from there. Don't add code that
  links config into `/mnt/c`.

## Git accounts

State lives in `~/.config/git/accounts`, one line per account:

```
label|name|email|host|alias|folder|keyfile|settings_url
```

- Account 1 is the default: global `user.name` and `user.email`, empty folder.
- Other accounts get `~/.config/git/accounts.d/<label>.gitconfig`, included
  with `includeIf.gitdir:<folder>/`. The default account gets one only when a
  folder rule needs it (e.g. a personal folder inside a work folder).
- **Folder rules** (the `includeIf` entries pointing into `accounts.d/`) are
  owned by `bin/orbit-account`; don't write them with `git config` directly.
  It keeps them sorted widest folder first, deepest last (git uses the last
  matching include, so the most specific folder wins), reads them with
  `--null` (paths can contain spaces) and removes them with
  `--remove-section` (so no empty sections are left to reuse).
- `install.sh` uses `orbit-account --dump` before rewriting accounts and
  `--restore` after: main folders, extra folders from the questions, and
  rules added with `orbit account` are written back; rules for labels that
  no longer exist are dropped.
- Test folder rules without touching your real `~/.gitconfig`: give
  `bin/orbit-account` a temp `HOME` with an accounts file, then run
  `git -C <repo> config user.email` to see which rule git applied.
- The SSH config is a managed block between `# >>> orbit git accounts >>>` and
  `# <<< orbit git accounts <<<`. Replace only that block; never touch the
  user's other SSH config.
- The first account on a host uses the real host name; later accounts on the
  same host get an alias (`github-<label>`) plus `url.insteadOf` rewrites.
- GitHub goes over `ssh.github.com:443` (works behind firewalls that block
  port 22). Azure DevOps uses RSA keys.
- `gclone` in `zsh/zshrc` reads the same file, and asks `orbit-account --label`
  which account the current folder uses. If you change the format, update
  both, and keep reading old lines.
- Private keys never leave `~/.ssh` and are never printed or committed.

## Claude skills

- A **pack** is a Claude Code plugin from a GitHub marketplace. Packs are
  defined in the `SKILL_PACK_*` maps in `install.sh` (name, one-letter tag,
  marketplace repo, `plugin@marketplace`, home page).
- Install with `claude plugin marketplace add <repo>` then
  `claude plugin install <plugin@marketplace> --scope user`. Both are
  non-interactive and safe to re-run. Packs install whole: don't copy single
  skill folders into `~/.claude/skills` (skills call each other by plugin
  name, and superpowers needs its session-start hook).
- `claude/skills_catalog.txt` is what the menu shows: one skill per line,
  `category|pack|skill|description`, grouped by category in menu order. It
  must list exactly the skills each plugin ships (for Matt Pocock's pack,
  only those in its `plugin.json`, not `in-progress/` or `misc/`). When you
  add or update a pack, install it into a temp `HOME` and check the list.
- `choose_skill_packs` asks right after `choose_components`, so the install
  runs unattended. `SKILL_PACKS` answers it; with `YES=1` or `COMPONENTS`
  and no `SKILL_PACKS`, all packs are installed.
- Test without touching your real `~/.claude`:
  ```bash
  HOME=$(mktemp -d) SKILL_PACKS=superpowers INSTALL_SH_NO_MAIN=1 ORBIT_DIR="$PWD" \
    bash -c 'source ./install.sh; choose_skill_packs; install_claude_skills'
  ```

## Prompt theme (`posh/orbit.omp.json`)

- The schema is `version: 3`, and segment settings go under **`options`** (not
  `properties`). Run `oh-my-posh config export` to check that keys survive.
- Gruvbox palette entries are referenced as `p:<name>`. Don't introduce raw hex in segments.
- The path segment uses `style: folder` (current folder only).
- There is no `transient_prompt`: past prompts keep the full design on purpose.
- Branch truncation uses `branch_template` (the old `branch_max_length` was removed upstream).
- The right-hand block uses `overflow: hide`, so narrow terminals don't wrap.
- The date (`02/01/2006`, i.e. DD/MM/YYYY) is an `rprompt` block, so it sits
  on the input line under the time. Preview it with `oh-my-posh print right`.
- The git account (`Your Name (label)`) comes from `$ORBIT_GIT_ACCOUNT`, set
  by `_orbit_git_account` in `zsh/zshrc` (a `precmd` hook that must run
  before oh-my-posh's). It matches `git config user.email` to the accounts
  file. Test the theme part with `ORBIT_GIT_ACCOUNT="Name (work)" oh-my-posh print …`.

# Testing

Run the test suite before every commit. It must end with `0 failed`:

```bash
bash tests/run_tests.sh
```

It runs shellcheck, the syntax checks, the prompt theme (render, account,
date, options surviving `config export`), the skills catalog format,
`orbit account`, `gclone`, the `orbit` command, `orbit doctor`, and a
scripted git-accounts install with `ssh` stubbed out. Everything happens in
throwaway `HOME` folders. GitHub Actions (`.github/workflows/checks.yml`)
runs the same script on every push and pull request; a red check blocks
nothing by itself, but don't merge until it's green.

**When you add behaviour, add a test** for it in `tests/run_tests.sh`
(`check`, `expect_eq`, `expect_has`, `expect_fails`). Make sure a new test
fails when the code is wrong: break the code on purpose once and watch it fail.

Run the installer without touching your real home folder:

```bash
HOME=$(mktemp -d) SKIP_WINDOWS=1 COMPONENTS="zsh,oh_my_posh" ./install.sh
```

Test menus and git-account questions with scripted answers. `TTY_IN` points
the prompts at a file, and `INSTALL_SH_NO_MAIN=1` lets you source the script
and call single functions:

```bash
printf '%s\n' n "1 4-5" y > /tmp/answers
TTY_IN=/tmp/answers INSTALL_SH_NO_MAIN=1 bash -c 'source ./install.sh; detect_env; choose_components'
```

Windows-side steps (font install, winget, Terminal settings) can only be
fully tested on a real Windows + WSL machine. Say so in the PR if you
couldn't.

# Git workflow

## Branches

- `main` is always releasable. Don't commit to it directly.
- `feat/<short-name>`, `fix/<short-name>`, `docs/<short-name>`, `chore/<short-name>` for work.
- `<short-name>` is **always exactly three words**, lowercase, joined with
  hyphens: `fix/windows-drive-branch`, `feat/kubernetes-context-segment`,
  `docs/readme-troubleshooting-winget`. Not `fix/prompt` or
  `fix/git-branch-on-windows-drive`.
- `release/<x.y.z>` to prepare a release (version bump, changelog). Merge it to `main` with a pull request.

## Commit messages: Conventional Commits

```
<type>(<optional scope>): <summary>

<optional body: what and why, wrapped at ~72 chars, bullets welcome>
```

- **type:** `feat` (new capability), `fix` (bug fix), `docs` (README,
  CLAUDE.md, comments), `refactor` (no behaviour change), `style`
  (formatting), `test`, `chore` (version bumps, tooling), `ci`.
- **scope** (optional): `installer`, `prompt`, `zsh`, `git-accounts`,
  `windows`, `font`, `vscode`, `conda`, `readme`, `release`.
- **summary:** imperative mood ("add", not "added"), lowercase, no full stop,
  at most about 72 characters.
- **One logical change per commit.** Don't mix a feature with an unrelated fix.
- **No `Co-Authored-By` trailers** (or any other AI attribution line) in
  commit messages or PR descriptions. The message ends with the summary
  or body.
- **Breaking changes** (renamed options, changed accounts-file format, changed
  default paths): add `!` after the type and a `BREAKING CHANGE:` line in the body.

Examples:

```
feat(prompt): add kubernetes context segment
fix(installer): show progress bar for nerd font download
fix(vscode): refresh winget sources and retry on failure
docs(readme): add troubleshooting row for winget 0x8a15000f
chore(release): bump version to 1.0.2
feat(git-accounts)!: store accounts as TOML

BREAKING CHANGE: ~/.config/git/accounts is migrated on next run.
```

## Releases

orbit uses Semantic Versioning: `MAJOR.MINOR.PATCH`.

| Bump | When |
|---|---|
| PATCH (1.0.**1**) | fixes only |
| MINOR (1.**1**.0) | new components, new options, new prompt segments |
| MAJOR (**2**.0.0) | breaking changes to options, paths or file formats |

To release:

1. `git switch -c release/<x.y.z>`
2. Update `VERSION`, the version badge in `README.md`, and add a
   `## <x.y.z> (DD/MM/YYYY)` section at the top of `CHANGELOG.md`.
3. Commit: `chore(release): v<x.y.z>`, then push and open a pull request to `main`.
4. After merging, tag `main`: `git tag -a v<x.y.z> -m "orbit v<x.y.z>"`, then `git push origin v<x.y.z>`.
5. Optional: create a GitHub Release from the tag, using the changelog section as notes.

# Documentation

**When you change behaviour, update the docs in the same change:**

- `README.md`: the component table, install steps, what the installer asks,
  options, troubleshooting, and any "pick N" numbers.
- `CHANGELOG.md`: one bullet per user-visible change, under the upcoming version.
- `CLAUDE.md`: if you change how the installer is built, the accounts file
  format, testing, or conventions.

Style:
- The README is written for **any user**: second person, plain words, no
  "my", no personal details.
- Dates are written DD/MM/YYYY.
- Commands are copy-paste ready, in fenced blocks with a language
  (`bash`, `powershell`).
- Prefer tables for reference material and numbered steps for procedures.

# Things never to commit

- Real usernames, emails, company names, hostnames or Windows paths (use the placeholders).
- SSH keys, tokens, `.env` files, or anything from `~/.ssh`.
- `*.bak.*` backups, `__pycache__/`, or a user's `~/.zshrc.local` (`.gitignore` covers these).
- Files with Windows line endings in Linux scripts (`.gitattributes` enforces LF).
