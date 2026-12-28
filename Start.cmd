@echo off
rem Usage: Start.cmd [path\to\config.txt]
set "CFG=%~f1"
if "%~1"=="" set "CFG=%~dp0config.txt"
start "" powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "%~dp0AppWatchdog.ps1" -ConfigPath "%CFG%"
