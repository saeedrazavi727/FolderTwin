@echo off
rem FolderTwin - run the full job now (copy + cleanup), CLI mode
setlocal
cd /d "%~dp0"
powershell.exe -NoProfile -File "%~dp0job.ps1" --run
echo.
pause
