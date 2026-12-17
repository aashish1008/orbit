<p align="center">
  <img src="assets/orbit-logo.svg" alt="orbit: wsl dev setup" width="560">
</p>

<p align="center">One command to turn a fresh WSL install into a ready-to-use AI/dev workstation.</p>

| What | Where it ends up |
|---|---|
| zsh (default shell) + autosuggestions + syntax highlighting | `~/.zshrc` → `zsh/zshrc` |
| oh-my-posh with my Gruvbox theme | `~/.config/posh/orbit.omp.json` → `posh/orbit.omp.json` |
| JetBrainsMono Nerd Font | Windows (per user, no admin) + `~/.local/share/fonts` |
| Windows Terminal | font set to the Nerd Font, Gruvbox Dark colour scheme |
| VS Code (Windows) | installed via winget, WSL/Python/Jupyter extensions, terminal font set |
| git | sane defaults + as many accounts as you want over SSH (asked during install) |
| Miniconda | `~/miniconda3`, base not auto-activated |
| zoxide, herdr, Claude Code | `~/.local/bin` |

## Fresh laptop

**Step 0 (once):** install WSL from an admin PowerShell, reboot, and create your Linux user. Then open Windows Terminal once, so its settings file exists.
```powershell
wsl --install -d Ubuntu
```

Then pick **one** of these:

**A. From the zip (recommended)**

1. In Windows, right-click `orbit-v1.0.0.zip` → **Extract All**.
2. In Ubuntu, go into the extracted folder and run the installer (`ls /mnt/c/Users/` shows your Windows name):
   ```bash
   cd /mnt/c/Users/<windows-name>/Downloads/orbit-v1.0.0/orbit
   ./install.sh
   ```

That's it. When started from the Windows drive, orbit copies itself to `~/orbit` (your Linux home) and continues from there, so your shell never depends on the Downloads folder. It also fixes Windows line endings automatically. Afterwards you can delete the copy in Downloads.

**B. From GitHub (after you publish it)**
```bash
curl -fsSL https://raw.githubusercontent.com/aashish1008/orbit/main/install.sh | bash
```
This clones into `~/orbit` automatically.

**C. From Windows with a double-click**

Extract the zip in Windows and double-click **`Install-Orbit.cmd`**. It copies orbit into `~/orbit` inside WSL and starts the installer there.

## What the installer asks

1. **Install everything?** `y` for all, `n` to type numbers (`1 3 4 5 9`, `1-5`), `q` to quit.
   Items install in this order, each after what it needs:

   | # | Item | Why here |
   |---|---|---|
   | 1 | Git | everything else uses it |
   | 2 | Git accounts (SSH) | needs Git; asks its questions early so the rest runs unattended |
   | 3 | zsh | your shell; the prompt and tools hook into it |
   | 4 | Nerd Font | needed for the prompt icons |
   | 5 | oh-my-posh | the prompt; needs the font |
   | 6 | VS Code | must exist before its font is set |
   | 7 | Terminal look | sets Windows Terminal + VS Code to the font |
   | 8 | Miniconda | Python environments |
   | 9 | zoxide | smarter `cd` |
   | 10 | herdr | agent multiplexer |
   | 11 | Claude Code | AI coding agent |

2. **sudo password**: your **Ubuntu** password (nothing shows as you type; that's normal).
3. **Git accounts**: how many, whether to protect keys with a passphrase, then for each one: label (`personal`, `work`), provider (`1` = GitHub), name, email, and for extra accounts their folder (`~/work`).
4. **Add each SSH key**: the key is copied to your clipboard and GitHub's "add SSH key" page opens.
   Sign in to **that** account in the browser, paste the key, click **Add SSH key**, go back and press **Enter**. It should say *SSH login works*.
5. **Summary**: ✓ installed, ✗ failed, – not selected.

## After it finishes

1. Close Windows Terminal completely and open it again (loads zsh, the font and colours).
2. Run `claude` to sign in to Claude Code.
3. Run `code .` to check VS Code opens connected to WSL.
4. Run `gwho` to check which git identity a folder uses.

## Everyday use

| Task | Command |
|---|---|
| Clone a personal repo | `git clone git@github.com:<owner>/<repo>.git` (anywhere) |
| Clone a work repo | `cd ~/work && gclone git@github.com:<org>/<repo>.git` |
| Which identity am I using? | `gwho` |
| List git accounts | `gaccounts` |
| Jump to a folder | `z <part-of-name>` |
| Activate a conda env | `ca <env>` (`cda` to deactivate) |
| Go to orbit / reload shell | `orbit` / `reload` |
| Add something you skipped | `cd ~/orbit && ./install.sh` and pick its number |
| Change git accounts | `./install.sh`, pick `2`, answer `y` to "Set them up again?" |

## Troubleshooting

| Problem | Fix |
|---|---|
| `Permission denied` | Run it with bash instead: `bash install.sh` |
| `bad interpreter: /bin/bash^M` (rare; only if `install.sh` was edited in a Windows editor) | `sed -i 's/\r$//' install.sh` then `./install.sh` |
| Prompt shows boxes instead of icons | Restart Windows Terminal; if still boxes, re-run `./install.sh` and pick `4 7` |
| Font/colours not applied | Open Windows Terminal once, then re-run `./install.sh` and pick `7` |
| `SSH login failed` | Check the key was added to the **right** GitHub account, then `ssh -T git@github.com` (or `git@github-work`) |
| `claude` / `herdr` / `z` not found | Open a new terminal (or run `reload`) so PATH updates |
| An item shows ✗ | Re-run `./install.sh` and pick just that number; it's safe to repeat |

## Publish to your GitHub

1. Replace `aashish1008` in `install.sh` and `README.md` with your username.
2. Push it:
   ```bash
   cd ~/orbit
   git init -b main && git add -A && git commit -m "orbit v1.0.0"
   gh repo create orbit --public --source . --push
   ```
3. Optional: in the repo's Settings → General → Social preview, upload `assets/orbit-social.png`.

The repo must be public for the `curl … | bash` one-liner to work. Never commit secrets; machine-specific settings and keys go in `~/.zshrc.local`, which is git-ignored.

## Git accounts (SSH)

During install you're asked how many accounts to set up. For each one the installer:

1. creates an SSH key (`~/.ssh/id_ed25519_<label>`, RSA for Azure DevOps),
2. adds a host entry to `~/.ssh/config` (GitHub goes over port 443, so office firewalls don't block it),
3. copies the public key to your Windows clipboard and opens the provider's "add SSH key" page,
4. waits for you to add it, then tests the login.

How identities are picked:

| Account | Used for | Clone with |
|---|---|---|
| 1st (e.g. `personal`) | every repo outside the other folders | `git clone git@github.com:<owner>/<repo>.git` |
| others (e.g. `work`) | repos under their folder, e.g. `~/work` | `cd ~/work && gclone git@github.com:<owner>/<repo>.git` |

Inside a folder, commits use that account's name/email and pushes use its key automatically. `gclone` is needed only for the first clone, because git's per-folder settings apply once the repo exists.

Helpers: `gwho` (which identity this repo uses), `gaccounts` (list accounts). To change accounts later, re-run `./install.sh` and answer **y** to "Set them up again?". Private keys never leave `~/.ssh`.

## Already cloned

```bash
cd ~/orbit && ./install.sh
```

Re-running is safe: installed tools are skipped (oh-my-posh is updated to latest), existing config files are backed up as `*.bak.<timestamp>` before being replaced with symlinks, and the Windows Terminal / VS Code settings files are backed up before they're edited.

## Options

| Env var | Effect |
|---|---|
| `YES=1` | install everything without asking |
| `COMPONENTS="zsh,git,miniconda"` | install only these, without asking (`zsh git git_accounts oh_my_posh nerd_font miniconda zoxide herdr claude_code vscode windows_apps`) |
| `ORBIT_DIR=<path>` | where the repo lives (default `~/orbit`) |
| `SKIP_WINDOWS=1` | Linux only: no Windows font, VS Code or terminal changes |
| `SKIP_TERMINAL_THEME=1` | set the font in Windows Terminal but keep your colours |
| `NERD_FONT`, `NERD_FONT_FACE` | use another Nerd Font, e.g. `NERD_FONT=FiraCode NERD_FONT_FACE="FiraCode Nerd Font"` |

## Customising

- Machine-specific shell settings (work proxies, API env vars, extra aliases) go in `~/.zshrc.local`, which is never committed.
- Edit the prompt in `posh/orbit.omp.json`; changes apply in the next prompt because `~/.config/posh` is a symlink.
- Preview the theme: `oh-my-posh print primary --config ~/.config/posh/orbit.omp.json --shell zsh`.

## Layout

```
Install-Orbit.cmd                  double-click launcher for Windows
install.sh                         main installer (each step independent; summary at the end)
VERSION, CHANGELOG.md, LICENSE     release info
assets/                            logo (SVG), icon, social preview PNG
zsh/zshrc                          shell config
posh/orbit.omp.json                oh-my-posh theme
windows/install_from_windows.ps1   copies orbit into WSL and runs install.sh
windows/install_nerd_font.ps1      per-user font install on Windows
windows/configure_windows_apps.py  sets font in Windows Terminal + VS Code
```
