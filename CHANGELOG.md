# Changelog

## 1.1.0 (17/12/2026)

- Prompt: shows which git account the repo uses, as `Your Name (label)` (e.g. `personal` or `work`), matched from `~/.config/git/accounts`
- Prompt: today's date (DD/MM/YYYY) on the right of the input line, under the time
- Prompt: the active conda/Python env now shows with a panda icon and the env name
- New item **Claude skills** (12): installs the superpowers and Matt Pocock skill packs as Claude Code plugins. The installer shows every skill grouped by category, then asks which packs you want. `SKILL_PACKS` installs them without asking
- New item **Claude status line** (13): five designs for the bar under Claude Code's input (gruvbox, boxed, pills, table, gauge) showing the model, folder, branch, context used, session tokens, cost and the 5-hour and weekly limits, with colours that turn yellow and red as they fill. The installer shows all five and asks which one; `orbit claude-theme` switches later, and `CLAUDE_THEME` answers without asking. Cost can be shown in another currency through `~/.config/orbit/claude-statusline.conf`. `orbit doctor` checks it's set
- New item **GitHub CLI** (14): installs `gh` from GitHub's apt repo, so you can open pull requests, watch Actions runs and work with issues from the terminal. It asks early whether to log you in (`GH_LOGIN=1` answers yes); the browser login runs at the end of the step, names the GitHub account from your git accounts, and uses your SSH setup without making a new key. Unattended installs don't log in, and `orbit doctor` reminds you until you have
- Claude status line fixes: totals start again when a transcript is rewritten, sessions without an id no longer share totals, cache files older than 30 days are removed, the context numbers match the percentage, git on the Windows drive is asked at most every few seconds, `theme = x` with spaces is read everywhere, and comments in `settings.json` are kept. `orbit claude-theme` accepts a name and shows the backup path; the installer accepts `08`, names the currency in use, and `orbit doctor` no longer warns if you never set up the status line
- `orbit doctor` and the installer no longer report a failed SSH login for Azure DevOps when the key works (Azure now replies only "shell request failed on channel 0", which means the key was accepted)
- `orbit doctor` no longer runs `code --version` (on WSL it could start a VS Code server download and hang)
- The installer can be left at any question: **Ctrl+C** (or `q`, or Ctrl+Q outside herdr) quits with a summary of what was done, stopped and not started, and `s` skips the item a question belongs to (skill packs, status line design, git accounts) while the rest installs. Skipping or quitting in the git account questions changes nothing (keys and folders are created after the last question). Ctrl+C during an install also stops the command behind the spinner. `orbit claude-theme` cancels with `q`
- Running `./install.sh` from the Windows drive a second time no longer fails with "Permission denied" while copying to `~/orbit` (read-only git files from the earlier copy are now replaced). The same fix applies to the `Install-Orbit.cmd` launcher
- The installer reloads your shell when it finishes, so the new setup works without reopening the terminal (`ORBIT_NO_RELOAD=1` turns this off)
- New `orbit --reload` restarts the shell with the latest orbit config (`orbit` alone still goes to `~/orbit`). It replaces the `reload` alias, which is removed. Shells still running 1.0.x need one `exec zsh` first; `source ~/.zshrc` in such a shell now also works
- New `orbit account`: pick which git account a folder and every repo in it uses (`orbit account work`), see why a folder uses an account, list or remove folder rules. The most specific folder wins, so a personal folder can sit inside a work folder
- Git accounts setup also asks for other folders per account (e.g. office repos on the Windows drive); pasted Windows paths are accepted
- Re-running git accounts setup keeps folder rules added with `orbit account`, and now also removes old rules for folders with spaces in their path
- `gclone` now uses the account from `orbit account` folder rules, not only each account's main folder (matters when two accounts share a server, e.g. two GitHub accounts)
- New `orbit doctor`: a read-only check of orbit's links, shell, prompt, the Nerd Font on Windows, git, each git account (SSH key, SSH config, a live login test), folder rules and the repo you're in, with a fix for every problem. `--offline` skips the SSH tests
- Shells that were already open (other tabs, herdr panes) show a one-time notice to type `orbit --reload` when orbit's shell config changes

## 1.0.2 (17/12/2026)

- Prompt: the git branch now shows in repos on the Windows drive (`/mnt/c/...`) even when Windows Git (`git.exe`) isn't on the WSL PATH (falls back to Linux git)

## 1.0.1 (17/12/2026)

- Progress bars for big downloads (font, Miniconda, oh-my-posh) and a live spinner with elapsed time for slow silent steps (apt, Windows font install, winget, VS Code extensions, Miniconda install)
- Installer prompts are always visible (the "Press Enter once the key is added" prompt could stay hidden)
- Running from the Windows drive (/mnt/c/...) now copies orbit to ~/orbit automatically; Windows line endings are fixed automatically
- Items install in dependency order
- README rewritten as a general guide (contents, install options, installer walkthrough, git accounts, customising, troubleshooting, updating, uninstalling)
- Clear error when installing via curl without setting the repo (placeholder `YOUR_GITHUB_USERNAME`)
- Prompt: previous prompts keep the full design (no more collapsing to a plain `HH:MM ❯`), and the path shows just the current folder name (e.g. `Pluto` instead of a long `/mnt/c/...` path)
- VS Code is now a highlighted prerequisite (install it on Windows first, with "Add to PATH", per Microsoft's WSL + VS Code guide); orbit checks for it at start and can open the download page
- VS Code: winget uses only the main source (avoids Microsoft Store source errors), refreshes sources and retries on failure, and prints exact fix steps if it still fails

## 1.0.0 (17/12/2026)

First release.

- One-command installer with an intro screen: install everything, or pick items by number
- zsh with autosuggestions and syntax highlighting, set as the default shell
- oh-my-posh with the orbit Gruvbox theme (two lines, git status, exit code, command time, collapsing old prompts)
- JetBrainsMono Nerd Font installed on Windows and Linux; Windows Terminal and VS Code set to it, with a Gruvbox Dark scheme
- Git defaults, plus any number of git accounts over SSH (per-folder identities, `gclone`, `gwho`, `gaccounts`)
- Miniconda, zoxide, herdr, Claude Code
- VS Code on Windows with the WSL, Python and Jupyter extensions
- `Install-Orbit.cmd` launcher to start everything from Windows with a double-click
