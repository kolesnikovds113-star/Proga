@echo off
setlocal
powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File "%~dp0Reliability.ps1"
if errorlevel 1 pause
