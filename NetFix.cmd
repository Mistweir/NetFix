@echo off
chcp 65001 >nul
setlocal
cd /d "%~dp0"
title NetFix v2
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0netfix.ps1" %*
exit /b %ERRORLEVEL%
