<p align="center">
  <img src="assets/orbit-logo.svg" alt="orbit: wsl dev setup" width="560">
</p>

<p align="center">
  One command to turn a fresh WSL install into a ready-to-use AI/dev workstation.
</p>

<p align="center">
  <a href="CHANGELOG.md"><img alt="version" src="https://img.shields.io/badge/version-1.1.0-fe8019"></a>
  <a href="LICENSE"><img alt="license" src="https://img.shields.io/badge/license-MIT-b8bb26"></a>
  <img alt="platform" src="https://img.shields.io/badge/platform-WSL%202%20%7C%20Ubuntu-83a598">
</p>

---

## Contents

- [What you get](#what-you-get)
- [Before you start](#before-you-start)
- [Install](#install)
- [What the installer asks](#what-the-installer-asks)
- [After installing](#after-installing)
- [Git accounts (SSH)](#git-accounts-ssh)
- [Claude skills](#claude-skills)
- [Claude status line](#claude-status-line)
- [Everyday use](#everyday-use)
- [Customising](#customising)
- [Options](#options)
- [Troubleshooting](#troubleshooting)
- [Updating](#updating)
- [Uninstalling](#uninstalling)
- [Project layout](#project-layout)
- [License](#license)

---

## What you get

| # | Item | What it does |
|---|---|---|
| 1 | **Git** | Sensible defaults: `main` branch, auto-prune, VS Code as editor |
| 2 | **Git accounts (SSH)** | Any number of accounts (GitHub, GitLab, Azure DevOps, Bitbucket), each with its own SSH key and per-folder identity |
| 3 | **zsh** | Default shell, with autosuggestions and syntax highlighting |
| 4 | **Nerd Font** | JetBrainsMono Nerd Font on Windows and Linux, for prompt icons |
| 5 | **oh-my-posh** | The orbit prompt: Gruvbox colours, git status, git account (e.g. `Your Name (work)`), conda env (panda icon + env name), exit code, command duration, time and date |
| 6 | **VS Code** | Checks VS Code on Windows and adds the WSL, Python and Jupyter extensions |
| 7 | **Terminal look** | Sets Windows Terminal and the VS Code terminal to the Nerd Font, with a Gruvbox Dark scheme |
| 8 | **Miniconda** | Python and conda environments in `~/miniconda3` |
| 9 | **zoxide** | Smarter `cd`: jump to folders with `z <name>` |
| 10 | **herdr** | Terminal multiplexer for running AI coding agents |
| 11 | **Claude Code** | Anthropic's coding agent for the terminal |
| 12 | **Claude skills** | Skill packs for Claude Code: [superpowers](https://github.com/obra/superpowers) and [Matt Pocock's skills](https://github.com/mattpocock/skills). You see every skill grouped by category, then pick the packs |
| 13 | **Claude status line** | Five designs for the bar under Claude Code's input: model, folder, branch, context used, tokens, cost, and your 5-hour and weekly limits. You see all five, then pick one |
| 14 | **GitHub CLI** | `gh` from GitHub's own apt repo: open pull requests, watch Actions runs and work with issues from the terminal. Offers to log you in to GitHub in your browser at the end (uses your SSH setup, no new key) |

Items install in this order, each after the things it needs. You can install everything or pick only some.

The prompt looks like this:

```
╭─ 󰏚 myenv ·  my-project ·  feature/login  +2  ?3 ~1 ·  Your Name (work)   ✗ 1  ⏳ 4.2s  🕐 14:20
╰─❯                                                                               📅 17/12/2026
```

---

## Before you start

Do these once, in this order:

> **1. Install WSL.** In an **admin** PowerShell, then reboot and create your Linux user:
> ```powershell
> wsl --install -d Ubuntu
> ```
>
> **2. Install VS Code on Windows, not inside WSL.** This follows Microsoft's guide,
> [Get started using VS Code with WSL](https://learn.microsoft.com/windows/wsl/tutorials/wsl-vscode).
> - Download the **Windows** installer from https://code.visualstudio.com/download
> - During setup, at **Select Additional Tasks**, tick **Add to PATH**. This is what makes `code .` work from WSL.
> - Don't install VS Code inside Ubuntu. The WSL extension runs a small VS Code Server inside Linux for you.
>
> **3. Open Windows Terminal once,** so its settings file exists for the font setup.

orbit checks step 2 when it starts. If VS Code isn't installed yet, it shows a reminder and can open the download page. You can also continue, and orbit tries to install VS Code with winget.

---

## Install

Choose **one** way. In every command, replace `aashish1008` with the GitHub account that hosts the copy of orbit you're installing (yours if you forked it), and `<windows-user>` with your Windows user name (`ls /mnt/c/Users/` shows it).

### A. From GitHub (one command)

```bash
curl -fsSL https://raw.githubusercontent.com/aashish1008/orbit/main/install.sh \
  | ORBIT_REPO=https://github.com/aashish1008/orbit.git bash
```

It clones orbit into `~/orbit` and starts the installer.

### B. With git

```bash
git clone https://github.com/aashish1008/orbit.git ~/orbit
cd ~/orbit
./install.sh
```

### C. From a downloaded zip

1. In Windows, right-click the zip, choose **Extract All**.
2. In Ubuntu:
   ```bash
   cd /mnt/c/Users/<windows-user>/Downloads/orbit-v1.1.0/orbit
   ./install.sh
   ```

When started from the Windows drive (`/mnt/c/...`), orbit copies itself to `~/orbit` and continues from there, so your shell never depends on the Downloads folder. It also fixes Windows line endings automatically.

### D. From Windows with a double-click

Extract the zip and double-click **`Install-Orbit.cmd`**. It copies orbit into `~/orbit` inside WSL and starts the installer there.

> **Tip:** keep orbit in `~/orbit` (your Linux home). Your shell config and prompt theme are linked to it, and files inside Linux are much faster than files on `/mnt/c`.

---

## What the installer asks

1. **Install everything?** `y` for all, `n` to type numbers (`1 3 4 5 9`, `1,3`, or `2-6`), `q` to quit. If you pick items that need others (for example oh-my-posh without the Nerd Font), it warns you.
2. **sudo password:** your **Ubuntu** password. Nothing shows as you type; that's normal.
3. **Git accounts:** how many, whether to protect keys with a passphrase, then for each account: label (`personal`, `work`), provider (`1` GitHub, `2` GitLab, `3` Azure DevOps, `4` Bitbucket), name, email, and for extra accounts the folder their repos live in (default `~/<label>`) plus any other folders, such as office repos on the Windows drive (blank to skip).
4. **Add each SSH key:** the public key is copied to your clipboard and the provider's "add SSH key" page opens.
   - Sign in to **that** account in the browser.
   - Paste the key with **Ctrl+V**, give it a title (e.g. `laptop-wsl`), and save.
   - Go back to the terminal and press **Enter**. orbit tests the login and confirms it works.
   - For Azure DevOps, go to **User settings → SSH public keys → New Key**.
5. **Claude skills** (if picked): a list of every skill, grouped by category (AI engineering, planning, system design, git, testing, productivity), then which packs to install: `1 2`, `all` or `none`.
6. **Claude status line** (if picked): the five designs with sample numbers, then `Which one? (1-5)`.
7. **GitHub CLI** (if picked and you're not logged in yet): `Log in to GitHub with gh now?` Press Enter for yes. At the end of that step `gh` shows a one-time code and opens github.com in your Windows browser: sign in (orbit names the GitHub account from your git accounts), enter the code, and you're done. It uses your SSH setup and makes no new key. Answer `n` to log in later with `gh auth login --git-protocol ssh --skip-ssh-key`.
8. **Changed your mind?** At any question, **Ctrl+C** (or typing `q`) quits and shows what was done so far; Ctrl+Q works too outside herdr. At an item's own questions (skill packs, status line design, GitHub login, git accounts), typing `s` skips just that item and the install carries on with the rest. Ctrl+C while something installs also stops cleanly, including the command behind the spinner. While typing an answer, Backspace, Ctrl+U (clear) and Ctrl+W (delete word) work.
9. **Progress:** big downloads show a progress bar, and slow steps show a spinner with a timer.
10. **Summary:** ✓ installed, ✗ failed, – not selected or skipped.

---

## After installing

1. **Your shell reloads by itself** when the installer finishes, with the new prompt and settings. In other tabs or herdr panes that were already open, type `orbit --reload` (orbit reminds you on their next prompt). If icons show as boxes, close Windows Terminal completely and open it again, so it picks up the new font.
2. Run `claude` to sign in to Claude Code.
3. In a project folder, run `code .`. The first time, VS Code installs its VS Code Server inside WSL, then opens with **WSL: Ubuntu** in the bottom-left corner.
4. In a repo, run `gwho` to check which git identity it uses.

---

## Git accounts (SSH)

The **first** account is your default and is used everywhere. Each **additional** account gets its own folder (e.g. `~/work`):

| Account | Used for | SSH key |
|---|---|---|
| 1st (e.g. `personal`) | every repo outside the other accounts' folders | `~/.ssh/id_ed25519_personal` |
| others (e.g. `work`) | repos under their folder, e.g. `~/work` | `~/.ssh/id_ed25519_work` (RSA for Azure DevOps) |

- **Commit name and email** are chosen by the folder the repo is in.
- **The SSH key** is chosen by the server, and, when two accounts share a server, by a host alias (`github-work`, for example) that orbit sets up for you.
- **GitHub connects over port 443,** so office firewalls that block SSH port 22 don't get in the way.

### Cloning

```bash
# default account, anywhere
git clone git@github.com:<owner>/<repo>.git

# another account, inside its folder
cd ~/work
gclone git@github.com:<org>/<repo>.git
```

`gclone` is only needed for the **first clone** when two accounts share the same server: git's per-folder settings apply only once a repo exists. If an account is the only one on its server (e.g. work on Azure DevOps, personal on GitHub), a normal `git clone` inside its folder works too.

`gclone` follows the same folder rules as `orbit account`, so it also picks the right account in folders you added with `orbit account <label>`.

### Repos outside the account folders

Repos outside an account's folder (for example office repos under `/mnt/c/...`) use the **default** account. To pick the account for a folder and every repo inside it, go there and run `orbit account`:

```bash
cd "/mnt/c/Users/<windows-user>/Documents/Office Projects"
orbit account work          # every repo in here now commits as "work"
```

| Command | What it does |
|---|---|
| `orbit account` | shows which account this folder uses, and why (default account or a folder rule) |
| `orbit account <label>` | makes this folder, and every repo in it, use `<label>` |
| `orbit account <label> <folder>` | same, for another folder (a pasted Windows path like `C:\Users\…` works too) |
| `orbit account --list` | every folder rule |
| `orbit account --remove [folder]` | removes the rule for this folder (or the one given) |

The most specific folder wins, so you can keep a personal project inside a work folder:

```
…/Office Projects        → work
…/Office Projects/side   → personal   (orbit account personal, run inside side)
```

The prompt shows the account on your next Enter. A repo that sets its own email in `.git/config` overrides every folder rule; `orbit account` warns you when that's the case.

### Helpers

| Command | Shows |
|---|---|
| `gwho` | name, email and remote the current repo will use (the prompt also shows the account as `Your Name (label)`) |
| `gaccounts` | all configured accounts |
| `orbit account` | which account this folder uses; see [Repos outside the account folders](#repos-outside-the-account-folders) |
| `ssh -T git@github.com` | tests an SSH login (use the alias, e.g. `git@github-work`, for extra accounts) |

To change accounts later, run `./install.sh`, pick `2`, and answer `y` to "Set them up again?". Private keys never leave `~/.ssh`.

---

## Claude skills

Skills teach Claude Code repeatable ways of working, such as planning before coding, test-driven development or reviewing a branch. orbit offers two packs. Each pack is a Claude Code plugin, and it installs with all of its skills.

| Pack | Skills | Source |
|---|---|---|
| `[S]` superpowers | 15 | [github.com/obra/superpowers](https://github.com/obra/superpowers) |
| `[M]` Matt Pocock skills | 27 | [github.com/mattpocock/skills](https://github.com/mattpocock/skills) |

What they cover:

| Category | Examples |
|---|---|
| AI engineering & development | `dispatching-parallel-agents`, `writing-skills`, `writing-for-agents`, `wizard` |
| Planning & workflow | `brainstorming`, `writing-plans`, `grill-me`, `to-spec`, `to-tickets`, `implement` |
| System design & architecture | `improve-codebase-architecture`, `codebase-design`, `domain-modeling`, `prototype` |
| Git & code review | `using-git-worktrees`, `finishing-a-development-branch`, `requesting-code-review`, `pr` |
| Testing & debugging | `test-driven-development`, `systematic-debugging`, `tdd`, `diagnosing-bugs` |
| Productivity & learning | `handoff`, `research`, `teach`, `wait-what` |

The full list with descriptions is in [`claude/skills_catalog.txt`](claude/skills_catalog.txt).

```bash
claude plugin list                                          # see what's installed
claude plugin update superpowers@superpowers-marketplace   # update a pack
claude plugin uninstall mattpocock-skills@mattpocock        # remove a pack
```

Skills load in the next `claude` session. Install without questions with `SKILL_PACKS="superpowers,mattpocock"` (see [Options](#options)).

---

## Claude status line

The status line is the bar under Claude Code's input. orbit has five designs, all in the Gruvbox colours:

| # | Name | Looks like |
|---|---|---|
| 1 | `gruvbox` | two lines: model, folder, branch, context bar; then tokens, cost, 5-hour and weekly limits with reset times |
| 2 | `boxed` | a three-line card drawn with box lines |
| 3 | `pills` | one line of rounded, coloured pills |
| 4 | `table` | labels (MODEL, REPO, BRANCH, CONTEXT, …) above the values |
| 5 | `gauge` | two lines of bars whose blocks turn green → yellow → red as they fill |

Percentages turn yellow from 50% and red from 80%, so you see when the context or a limit runs low.

```bash
orbit claude-theme      # show all five with sample numbers and pick one
orbit claude-theme 5    # switch straight to gauge (a number or a name)
orbit claude-theme      # then type a number or a name, e.g. pills
```

- The 5-hour and weekly limits show only on Claude Pro, Max and Ultra plans. With an API key they are left out.
- The cost is Claude Code's estimate at list prices, in US dollars. To show another currency, set it in `~/.config/orbit/claude-statusline.conf`:
  ```ini
  currency=S$
  usd_rate=1.35
  ```
- The context numbers match the percentage: Claude Code measures it against the auto-compact limit, which is smaller than the model's full window, so you may see `18% (36k/164k)`.
- orbit sets `statusLine` in `~/.claude/settings.json` and keeps your other settings and comments. The old file is saved as `settings.json.bak.<timestamp>` first.
- In a repo on the Windows drive (`/mnt/c`), git is slow, so the branch and the `*` for uncommitted changes refresh every few seconds instead of on every update.
- `orbit doctor` checks the status line only once you have set it up.

---

## Everyday use

| Task | Command |
|---|---|
| Jump to a folder you've visited | `z <part-of-name>` (`zi` for a picker) |
| Activate or deactivate a conda env | `ca <env>` / `cda` |
| Start Claude Code | `claude` (or `cl`) |
| Start herdr | `herdr` |
| Open the current folder in VS Code | `code .` |
| Open the current folder in Explorer | `explorer .` |
| Git shortcuts | `gs` status, `ga` add, `gc` commit, `gp` push, `gl` pull, `gd` diff, `glog` history |
| Reload the shell (after an install or `git pull`) | `orbit --reload` |
| Check the whole setup (shell, prompt, font, git accounts, SSH logins, folder rules) | `orbit doctor` (`--offline` skips the SSH tests) |
| Change the Claude Code status line design | `orbit claude-theme` |
| Open a pull request for the current branch | `gh pr create` |
| Log in to another GitHub account, then switch between them | `gh auth login --git-protocol ssh --skip-ssh-key`, then `gh auth switch` |
| Watch the GitHub Actions run for your last push | `gh run watch` |
| Go to orbit | `orbit` |
| Add something you skipped | `cd ~/orbit && ./install.sh`, then pick its number |

---

## Customising

- **Your own shell settings** (environment variables, aliases, work proxies) go in `~/.zshrc.local`. It's loaded automatically and never committed.
- **The prompt** lives in `posh/orbit.omp.json`. Changes apply on the next prompt, because `~/.config/posh/orbit.omp.json` is a link to it. Preview it with:
  ```bash
  oh-my-posh print primary --config ~/.config/posh/orbit.omp.json --shell zsh
  ```
- **Another Nerd Font:** run `NERD_FONT=FiraCode NERD_FONT_FACE="FiraCode Nerd Font" ./install.sh` and pick `4 7`.
- **Keep your own Windows Terminal colours:** run `SKIP_TERMINAL_THEME=1 ./install.sh` and pick `7`.

---

## Options

Set these before `./install.sh`, e.g. `YES=1 ./install.sh`:

| Variable | Effect |
|---|---|
| `YES=1` | install everything without asking |
| `COMPONENTS="git,zsh,miniconda"` | install only these, without asking (`git git_accounts zsh nerd_font oh_my_posh vscode windows_apps miniconda zoxide herdr claude_code claude_skills claude_statusline github_cli`) |
| `SKILL_PACKS="superpowers,mattpocock"` | Claude skill packs to install without asking (`none` for no packs). With `YES=1` or `COMPONENTS`, both packs are installed unless this is set |
| `GH_LOGIN=1` | log in to GitHub with `gh` without asking (`0` = don't). Unattended installs don't log in unless this is `1` |
| `CLAUDE_THEME=gauge` | Claude status line design without asking (`1`-`5` or a name). Unattended installs keep the design you already chose, or use `gruvbox` |
| `SKIP_WINDOWS=1` | Linux only: no Windows font, VS Code or terminal changes |
| `SKIP_TERMINAL_THEME=1` | set the font in Windows Terminal but keep your colours |
| `NERD_FONT`, `NERD_FONT_FACE` | use another Nerd Font |
| `ORBIT_REPO=<git url>` | repo to clone when installing with `curl … \| bash` |
| `ORBIT_DIR=<path>` | where orbit lives (default `~/orbit`) |
| `ORBIT_NO_RELOAD=1` | don't replace the installer with a fresh zsh at the end |

---

## Troubleshooting

| Problem | Fix |
|---|---|
| Not sure what's wrong | run `orbit doctor`: it checks everything and prints a fix for each problem |
| `Permission denied` running `./install.sh` | `bash install.sh` |
| `bad interpreter: /bin/bash^M` | the script was edited in a Windows editor: `sed -i 's/\r$//' install.sh` |
| `ORBIT_REPO still has the placeholder` | pass your repo: `ORBIT_REPO=https://github.com/<user>/orbit.git` (see [Install](#install)) |
| Prompt shows boxes instead of icons | restart Windows Terminal; if it's still boxes, re-run `./install.sh` and pick `4 7` |
| Font or colours not applied | open Windows Terminal once, then re-run `./install.sh` and pick `7` |
| VS Code ✗ with winget error `0x8a15000f` | admin PowerShell: `winget source reset --force` then `winget source update`, or install VS Code from code.visualstudio.com; then pick `6` |
| `code: command not found` in WSL | VS Code was installed without **Add to PATH**: reinstall it, tick that option, open a new terminal |
| `SSH login failed` | check the key was added to the **right** account, then test with `ssh -T git@<host-or-alias>` |
| Commits show the wrong email | run `orbit account` in the repo; fix it with `orbit account <label>` (see [Repos outside the account folders](#repos-outside-the-account-folders)) |
| Claude skills ✗ with "Claude Code isn't installed" | re-run `./install.sh` and pick `11 12` |
| Claude skills don't show up in Claude | start a new `claude` session; check with `claude plugin list` |
| Claude status line ✗ with "Claude Code isn't installed" | re-run `./install.sh` and pick `11 13` |
| No 5-hour or weekly numbers in the status line | they show only on Pro, Max and Ultra plans, after Claude's first reply |
| `gh` says "not logged in" or `orbit doctor` warns about the GitHub CLI | run `gh auth login --git-protocol ssh --skip-ssh-key` and follow the browser steps; orbit's SSH setup is reused, no new key is made |
| herdr panes still show the old prompt | herdr keeps its panes running, so they started before the install: type `orbit --reload` in each pane, or open a new pane |
| `claude`, `herdr` or `z` not found | open a new terminal or run `orbit --reload` |
| A step seems stuck | big downloads (font, Miniconda) can take a few minutes; the progress bar or spinner shows it's working |
| Any item shows ✗ | re-run `./install.sh` and pick just that number; it's safe to repeat |

---

## Updating

```bash
cd ~/orbit
git pull
./install.sh        # optional: only needed to apply installer changes
```

Changes to the prompt and shell config apply as soon as you open a new terminal, because they're linked to `~/orbit`.

---

## Uninstalling

orbit backs up anything it replaces as `*.bak.<timestamp>`. To undo it by hand:

```bash
chsh -s /bin/bash                          # back to bash
rm ~/.zshrc ~/.config/posh/orbit.omp.json  # remove orbit's links
ls ~/.zshrc.bak.* 2>/dev/null              # restore your old config if one was backed up
rm -rf ~/miniconda3                        # optional: remove Miniconda
rm -rf ~/orbit                             # remove orbit itself
```

SSH keys in `~/.ssh` and the Windows font are left in place on purpose.

---

## Project layout

```
Install-Orbit.cmd                  double-click launcher for Windows
install.sh                         main installer (each step independent; summary at the end)
VERSION, CHANGELOG.md, LICENSE     release info
assets/                            logo (SVG), icon, social preview image
zsh/zshrc                          shell config and git-account helpers
bin/orbit-account                  `orbit account`: which git account each folder uses
bin/orbit-doctor                   `orbit doctor`: read-only health check with fixes
tests/run_tests.sh                 test suite (also runs on GitHub for every push)
claude/skills_catalog.txt          Claude skills offered, by category and pack
claude/statusline.py               the Claude Code status line (5 designs)
posh/orbit.omp.json                oh-my-posh theme
windows/install_from_windows.ps1   copies orbit into WSL and runs install.sh
windows/install_nerd_font.ps1      per-user font install on Windows
windows/configure_windows_apps.py  sets the font in Windows Terminal and VS Code
```

---

## License

[MIT](LICENSE)
