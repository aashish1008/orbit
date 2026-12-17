@echo off
REM orbit: double-click from Windows to copy this folder into WSL and run the installer.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0windows\install_from_windows.ps1"
echo.
pause
