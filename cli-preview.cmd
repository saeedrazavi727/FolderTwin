@echo off
rem FolderTwin - preview only (nothing is changed), CLI mode
setlocal
cd /d "%~dp0"
powershell.exe -NoProfile -File "%~dp0job.ps1" --preview
echo.
pause
