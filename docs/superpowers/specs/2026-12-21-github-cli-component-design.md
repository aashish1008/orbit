# GitHub CLI component (short design)

Date: 21/12/2026. Approved in conversation.

## Why

orbit sets up git over SSH, but not GitHub's own features (pull requests,
Actions runs, issues). Without `gh`, opening a pull request means leaving the
terminal.

## What

- New installer item **14 `github_cli`** ("GitHub CLI"), last in the menu so
  items 1–13 keep their numbers. It only needs git (item 1, always first), and
  nothing depends on it.
- Installs `gh` the way GitHub recommends for Debian/Ubuntu: their signing key
  in `/etc/apt/keyrings/githubcli-archive-keyring.gpg`, their repo in
  `/etc/apt/sources.list.d/github-cli.list`, then `apt-get install gh`.
  Ubuntu's own `gh` package is often far behind. The key goes through
  `download`, and apt through `spin`.
- Idempotent: an existing `gh` gives "already installed".
- **Install only (no login during the install):** the run stays unattended.
  The step ends with the one-time command
  `gh auth login --git-protocol ssh --skip-ssh-key` (uses orbit's SSH setup and
  makes no extra key), or ✓ when already logged in.
- `orbit doctor`: ✓ with the version and the logged-in account, ! with that
  command as the fix when not logged in, or "not installed (optional)". It
  reads the login locally (`gh auth token`, `gh config get`), so `--offline`
  works.
- WSL/Linux only; nothing on Windows.

## Approaches considered

- Position 14 (picked) vs right after git accounts: the latter reads better in
  the menu but shifts items 3–13 and every "pick N" in the docs.
- Install only (picked) vs asking "log in now?" up front and running the
  browser login at the end: convenient, but needs someone at the keyboard.
- GitHub's apt repo (picked) vs Ubuntu's `gh` package (old) vs the release
  tarball (no updates through apt).

## Change (21/12/2026): log in during the install

Asked by the user after trying it: the installer now offers the login. An
early question (`Log in to GitHub with gh now?`, Enter = yes, `s` skips the
item, `GH_LOGIN=1/0` answers it) sets `GH_LOGIN_WANTED`; at the end of the step
`gh auth login --hostname github.com --git-protocol ssh --skip-ssh-key --web`
runs on the terminal, with `GH_BROWSER` set to Windows' URL handler on WSL.
It names the first github.com account from the git accounts file. Not asked
when already logged in or unattended. A failed login doesn't fail the step.
One account only; more with `gh auth login` and `gh auth switch`.
