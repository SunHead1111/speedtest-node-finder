@echo off
setlocal
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0speedtest-node-finder.ps1" -Interactive
