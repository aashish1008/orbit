# orbit: Windows-side launcher.
# Copies this orbit folder into your WSL home (~/orbit) and runs install.sh inside WSL.
# Started by Install-Orbit.cmd; safe to run again.
$ErrorActionPreference = 'Stop'

function Write-Step($msg) { Write-Host "==> $msg" -ForegroundColor DarkYellow }
function Fail($msg) { Write-Host "x $msg" -ForegroundColor Red; exit 1 }

$orbitRoot = Split-Path -Parent $PSScriptRoot
if (-not (Test-Path (Join-Path $orbitRoot 'install.sh'))) { Fail "install.sh not found next to this launcher ($orbitRoot)" }

Write-Step 'Checking WSL'
if (-not (Get-Command wsl.exe -ErrorAction SilentlyContinue)) {
    Fail 'WSL is not installed. In an admin PowerShell run:  wsl --install -d Ubuntu   then reboot and run this again.'
}
$distros = (wsl.exe -l -q) -replace "`0", '' | Where-Object { $_.Trim() -ne '' }
if (-not $distros) { Fail 'No WSL distribution found. Run:  wsl --install -d Ubuntu' }
Write-Host "    default distro: $((wsl.exe -l -q)[0] -replace "`0", '')"

Write-Step 'Copying orbit into WSL (~/orbit)'
$wslSrc = (wsl.exe wslpath -a ($orbitRoot -replace '\\', '/')).Trim()
if (-not $wslSrc) { Fail "Could not translate $orbitRoot to a WSL path" }
# Copy over the top of any existing ~/orbit (keeps your .git if you already cloned it),
# and strip Windows line endings in case the files were edited with a Windows editor.
$copy = @"
set -e
mkdir -p ~/orbit
cp -rTf '$wslSrc' ~/orbit
find ~/orbit -type f \( -name '*.sh' -o -name 'zshrc' -o -name '*.py' -o -name '*.json' \) -exec sed -i 's/\r$//' {} +
chmod +x ~/orbit/install.sh
echo "    copied to ~/orbit"
"@
wsl.exe bash -c ($copy -replace "`r", '')
if ($LASTEXITCODE -ne 0) { Fail 'Copy into WSL failed' }

Write-Step 'Starting the installer inside WSL'
wsl.exe bash -lc 'cd ~/orbit && ORBIT_NO_RELOAD=1 ./install.sh'
