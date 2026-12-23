@echo off
setlocal
powershell -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%~dp0fetch-model.ps1" %*
exit /b %ERRORLEVEL%
