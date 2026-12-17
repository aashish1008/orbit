# Installs .ttf fonts for the current Windows user (no admin needed).
# Called by install.sh from WSL:  powershell.exe -File install_nerd_font.ps1 -SourceDir <dir>
param(
    [Parameter(Mandatory = $true)][string]$SourceDir
)
$ErrorActionPreference = 'Stop'

$fontDir = Join-Path $env:LOCALAPPDATA 'Microsoft\Windows\Fonts'
$regPath = 'HKCU:\Software\Microsoft\Windows NT\CurrentVersion\Fonts'
New-Item -ItemType Directory -Force -Path $fontDir | Out-Null
if (-not (Test-Path $regPath)) { New-Item -Path $regPath -Force | Out-Null }

$added = 0; $skipped = 0
Get-ChildItem -Path $SourceDir -Filter '*.ttf' | ForEach-Object {
    $dest = Join-Path $fontDir $_.Name
    $valueName = "$($_.BaseName) (TrueType)"
    $alreadyRegistered = (Get-ItemProperty -Path $regPath -Name $valueName -ErrorAction SilentlyContinue) -ne $null
    if ((Test-Path $dest) -and $alreadyRegistered) {
        $skipped++
        return
    }
    Copy-Item -Path $_.FullName -Destination $dest -Force
    New-ItemProperty -Path $regPath -Name $valueName -Value $dest -PropertyType String -Force | Out-Null
    $added++
}

Write-Output ("Windows fonts: {0} installed, {1} already present ({2})" -f $added, $skipped, $fontDir)
