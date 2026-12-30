@echo off
rem FolderTwin - start the GUI (PowerShell window is hidden, no VBScript involved)
setlocal
cd /d "%~dp0"
start "" "%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -STA -WindowStyle Hidden -File "%~dp0ui.ps1"
exit /b 0
